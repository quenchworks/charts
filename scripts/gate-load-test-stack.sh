#!/usr/bin/env bash
# load-test-stack gate, on the current kind cluster, against the catalog's go-httpbin. Passes when:
#   - every image is a QuenchWorks build, and installing the stack starts no run,
#   - runs by hand and on the schedule are stored under the name of their Job,
#   - the dashboard's own queries, sent through Grafana, give the number of requests, failures and the 95th percentile
#     that fit each run,
#   - a run that misses its threshold is a failed Job with stored results,
#   - results survive new pods, and a pod in another namespace cannot reach Prometheus.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/load-test-stack
w="$(mktemp -d)"; pf=""
trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true; rm -r "$w"' EXIT
fail() { echo "::error::$1"; kubectl get jobs,pods || true; kubectl logs statefulset/load-test-prometheus --tail=8 || true; exit 1; }
helm dependency build "$chart" >/dev/null
helm install app oci://ghcr.io/quenchworks/charts/go-httpbin --version 1.0.2026121400 --wait --timeout 5m >/dev/null
svc="$(kubectl get svc -l app.kubernetes.io/instance=app -o jsonpath='{.items[0].metadata.name}:{.items[0].spec.ports[0].port}')"
script() { # <path>: 20 requests to it, 5 failing ones, and a threshold that allows a third to fail and half a second
  cat > "$w/test.js" <<J
import http from 'k6/http';
import { check, sleep } from 'k6';
export const options = { scenarios: {
  good: { executor: 'shared-iterations', vus: 2, iterations: 20, exec: 'good' },
  bad: { executor: 'shared-iterations', vus: 1, iterations: 5, exec: 'bad' } },
  thresholds: { http_req_failed: ['rate<0.33'], 'http_req_duration{scenario:good}': ['p(95)<500'] } };
export function good() { check(http.get('http://$svc$1'), { ok: (r) => r.status === 200 }); }
export function bad() { http.get('http://$svc/status/500'); sleep(3); }
J
}
up() { helm upgrade --install rtest "$chart" -f "$chart/ci/default-values.yaml" --set-file k6.script="$w/test.js" --wait --timeout 10m "$@" >/dev/null; }
script /get; up
imgs="$({ kubectl get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}'
  kubectl get cronjob rtest-k6 -o jsonpath='{.spec.jobTemplate.spec.template.spec.containers[0].image}{"\n"}'; } | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
[ -z "$(kubectl get jobs -o name)" ] || fail "installing the stack started a run"

run() { # <name> <Complete|Failed>
  kubectl create job "$1" --from=cronjob/rtest-k6 >/dev/null
  kubectl wait --for=condition="$2" "job/$1" --timeout=180s >/dev/null || { kubectl logs "job/$1" --tail=20; fail "run $1 is not $2"; }
}
run fast Complete
script /delay/1; up; run slow Failed
kubectl logs job/slow | grep -q 'thresholds' || fail "slow failed for another reason: $(kubectl logs job/slow --tail=5)"
script /get; up --set k6.cronjob.suspend=false --set-string 'k6.cronjob.schedule=* * * * *'
for _ in $(seq 30); do night="$(kubectl get jobs -o name | grep -m1 rtest-k6- || true)"; [ -n "$night" ] && break; sleep 5; done
[ -n "$night" ] || fail "the schedule started nothing"
kubectl wait --for=condition=Complete "$night" --timeout=180s >/dev/null || fail "the scheduled run failed"
up; night="${night#*/}"

pass="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
G=http://127.0.0.1:13000
forward() {
  [ -z "$pf" ] || { kill "$pf" 2>/dev/null; wait "$pf" 2>/dev/null; } || true
  kubectl rollout status deployment/rtest-grafana --timeout=180s >/dev/null 2>&1 || kubectl rollout status statefulset/rtest-grafana --timeout=180s >/dev/null
  kubectl rollout status statefulset/load-test-prometheus --timeout=180s >/dev/null
  kubectl port-forward svc/rtest-grafana 13000:3000 >/dev/null 2>&1 & pf=$!
  for _ in $(seq 30); do curl -fsS "$G/api/health" >/dev/null 2>&1 && return; sleep 2; done; fail "Grafana not reachable"
}
check() { python3 - "$G" "$pass" "$night" <<'P' || fail "the dashboard's numbers are wrong"
import base64, json, sys, urllib.parse as p, urllib.request as u
g, pw, night = sys.argv[1:]
def get(path):
    return json.load(u.urlopen(u.Request(g + path, headers={"Authorization": "Basic " + base64.b64encode(f"admin:{pw}".encode()).decode()}), timeout=30))
dash = get("/api/dashboards/uid/load-tests")["dashboard"]
rows, names = {}, {}
panel = next(x for x in dash["panels"] if x["type"] == "table")
rename = next(t for t in panel["transformations"] if t["id"] == "organize")["options"]["renameByName"]
for t in panel["targets"]:
    q = t["expr"].replace("$run", dash["templating"]["list"][0]["allValue"]).replace("$__range", "1h")
    r = get("/api/datasources/proxy/uid/results/api/v1/query?" + p.urlencode({"query": q}))["data"]["result"]
    for s in r: rows.setdefault(s["metric"]["testid"], {})[rename["Value #" + t["refId"]]] = float(s["value"][1])
for k, v in rows.items(): print(" ", k, v)
assert set(rows) == {"fast", "slow", night}, "wrong runs"
for k, v in rows.items():
    assert v["Requests"] == 25 and abs(v["Failed requests"] - 20) < 0.01 and v["Weakest check"] == 100, k
    lo, hi = (900, 1500) if k == "slow" else (0, 500)
    assert lo < v["95th percentile"] < hi, k
for x in dash["panels"]:   # every other panel has a query that Prometheus accepts and data for the runs
    if x["type"] == "table": continue
    q = x["targets"][0]["expr"].replace("$run", ".+").replace("$__rate_interval", "20s")
    r = get("/api/datasources/proxy/uid/results/api/v1/query?" + p.urlencode({"query": f"max_over_time(({q})[1h:5s])"}))["data"]["result"]
    assert "slow" in {s["metric"]["testid"] for s in r}, x["title"]
P
}
forward; check
echo "three runs, each with its own numbers"

kubectl delete pod -l app.kubernetes.io/instance=rtest --field-selector=status.phase=Running --wait >/dev/null
forward; check >/dev/null
kubectl create namespace other >/dev/null
prom="$(kubectl get svc load-test-prometheus -o jsonpath='{.spec.clusterIP}')"
reach() { # <namespace>
  kubectl -n "$1" run probe --image=ghcr.io/quenchworks/images/busybox:1.38.0 --restart=Never --command -- wget -q -T 8 -O /dev/null "http://$prom:9090/-/ready" >/dev/null
  for _ in $(seq 30); do s="$(kubectl -n "$1" get pod probe -o jsonpath='{.status.phase}')"; case "$s" in Succeeded|Failed) echo "$s"; return ;; esac; sleep 2; done; echo "$s"
}
[ "$(reach default)" = Succeeded ] || fail "a pod in the namespace cannot reach Prometheus"
[ "$(reach other)" = Failed ] || fail "a pod in another namespace reaches Prometheus"
echo "load-test-stack: no run by itself, runs by hand and on a schedule, a comparison, results survive: ok"
