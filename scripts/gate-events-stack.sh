#!/usr/bin/env bash
# events-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - an image that cannot be pulled, which failed before the install, is on the dashboard,
#   - the dashboard's own queries, sent through Grafana, count each event once, and its two filters work,
#   - nothing is lost or counted twice when Loki is down, the reader is killed and events happen meanwhile,
#   - the events are still there after Kubernetes deleted them,
#   - pods in other namespaces cannot reach the store.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/events-stack
pf=""; trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods -A -o wide || true; kubectl -n events logs deploy/events-reader --tail=30 || true; exit 1; }
helm dependency build "$chart" >/dev/null
kubectl create namespace shop >/dev/null; kubectl create namespace events >/dev/null
curlbox=curlimages/curl:8.17.0
kubectl run stranger --image=$curlbox --restart=Never --command -- sleep 3600 >/dev/null
kubectl -n shop run broken --image=registry.k8s.io/no-such-image:1 >/dev/null
kubectl wait --for=condition=Ready pod/stranger --timeout=180s >/dev/null
for _ in $(seq 30); do [ -n "$(kubectl -n shop get events --field-selector reason=Failed -o name)" ] && break; sleep 2; done

n=0
report() { # <pod> <count>: that many separate warnings about a pod
  local i now; now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for ((i=0; i<$2; i++)); do n=$((n+1)); cat <<Y
---
{apiVersion: v1, kind: Event, metadata: {name: gate-$n, namespace: shop}, type: Warning, reason: Evicted, message: "number $n", firstTimestamp: "$now", lastTimestamp: "$now", count: 1, source: {component: gate}, involvedObject: {apiVersion: v1, kind: Pod, namespace: shop, name: $1}}
Y
  done > /tmp/events-gate.yaml
  kubectl create -f /tmp/events-gate.yaml >/dev/null
}
report web 4   # before the install

helm install rtest "$chart" -n events -f "$chart/ci/default-values.yaml" --wait --timeout 10m >/dev/null
imgs="$(kubectl -n events get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"; echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
report web 3; report worker 2

pass="$(kubectl -n events get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
G=http://127.0.0.1:13000
kubectl -n events port-forward svc/rtest-grafana 13000:3000 >/dev/null 2>&1 & pf=$!
for _ in $(seq 30); do curl -fsS "$G/api/health" >/dev/null 2>&1 && break; sleep 2; done
check() { # <warnings about web> <warnings about worker>
  python3 - "$G" "$pass" "$@" <<'P' || fail "the dashboard is wrong"
import base64, json, sys, time, urllib.parse as p, urllib.request as u
g, pw, web, worker = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
def get(path):
    return json.load(u.urlopen(u.Request(g + path, headers={"Authorization": "Basic " + base64.b64encode(f"admin:{pw}".encode()).decode()}), timeout=30))
panels = {x["title"]: x for x in get("/api/dashboards/uid/events")["dashboard"]["panels"]}
def ask(title, namespace=".*", object=""):
    q = panels[title]["targets"][0]["expr"].replace("$namespace", namespace).replace("${object}", object).replace("$__range", "1h").replace("$__auto", "1h")
    path = "query_range" if "line_format" in q else "query"
    r = get(f"/api/datasources/proxy/uid/events/loki/api/v1/{path}?" + p.urlencode({"query": q, "limit": 1000}))["data"]["result"]
    assert not any("__error__" in (s.get("metric") or s.get("stream") or {}) for s in r), "a line that is not JSON"
    return r
def table(**k): return {(s["metric"].get("namespace"), s["metric"]["involvedObject_kind"], s["metric"]["involvedObject_name"], s["metric"]["reason"]): int(s["value"][1]) for s in ask("What went wrong", **k)}
want = {("shop", "Pod", "web", "Evicted"): web, ("shop", "Pod", "worker", "Evicted"): worker}
for i in range(40):
    t = table(); got = {k: v for k, v in t.items() if k[3] == "Evicted"}
    if got == want: break
    time.sleep(3)
print(" ", got)
assert got == want, want
assert t.get(("shop", "Pod", "broken", "Failed")), t
assert set(k[2] for k in table(object="WORK")) == {"worker"}, "the name filter"
assert table(namespace="default|kube-system").keys().isdisjoint(want), "the namespace filter"
one = lambda title, **k: int(ask(title, **k)[0]["value"][1])
assert one("Warnings", object="worker") == worker and one("Objects with warnings", object="worker") == 1
assert one("All events") > one("Warnings")
assert any(s["metric"]["reason"] == "Evicted" for s in ask("Warnings by reason"))
log = [v[1] for s in ask("All events, newest first", namespace="shop") for v in s["values"]]
assert any(l.startswith("Warning  shop Pod/broken  Failed: ") and "no-such-image" in l for l in log), log[:5]
assert sum("Evicted: number" in l for l in log) == web + worker, "the log"
P
}
check 7 2
echo "each event is counted once, those from before the install included"

kubectl -n events scale statefulset/events-loki --replicas=0 >/dev/null
kubectl -n events wait --for=delete pod/events-loki-0 --timeout=120s >/dev/null
report web 5; sleep 8
kubectl -n events delete pod -l app.kubernetes.io/name=fluent-bit --grace-period=0 --force >/dev/null 2>&1
report web 6
kubectl -n events rollout status deploy/events-reader --timeout=180s >/dev/null
report worker 3; sleep 5
kubectl -n events scale statefulset/events-loki --replicas=1 >/dev/null
kubectl -n events rollout status statefulset/events-loki --timeout=180s >/dev/null
check 18 5
echo "nothing lost and nothing counted twice with Loki down and the reader killed"

kubectl -n shop delete events --all >/dev/null; sleep 10
check 18 5 >/dev/null
echo "still there after Kubernetes deleted them"

loki="$(kubectl -n events get svc events-loki -o jsonpath='{.spec.clusterIP}')"
kubectl -n events run probe --image=$curlbox --restart=Never --command -- curl -fsS --max-time 8 "http://$loki:3100/ready" >/dev/null
kubectl -n events wait --for=jsonpath='{.status.phase}'=Succeeded pod/probe --timeout=90s >/dev/null || fail "a pod next to it cannot reach Loki"
if kubectl exec stranger -- curl -fsS --max-time 8 "http://$loki:3100/ready" >/dev/null 2>&1; then fail "a pod in another namespace reaches Loki"; fi
if [ -n "${SHOT:-}" ]; then echo "$pass" > "$SHOT"; fi
echo "events-stack: each event once, none lost, kept after Kubernetes deletes it: ok"
