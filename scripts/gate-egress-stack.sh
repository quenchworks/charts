#!/usr/bin/env bash
# egress-stack gate, on the current kind cluster. Needs the internet. Passes when:
#   - every image is a QuenchWorks build,
#   - a pod in the closed namespace gets out directly before the install, and only through the proxy after it,
#   - the dashboard's own queries, sent through Grafana, name the app behind each request, and count every one,
#   - an app with many refused requests raises the alert, and one with few does not,
#   - new pods of Vector and Loki neither lose a request nor count one twice,
#   - pods in other namespaces cannot reach the log.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/egress-stack
pf=""; trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods -A -o wide || true; kubectl -n egress logs ds/egress-log --tail=20 || true; kubectl -n egress logs deploy/egress-proxy --tail=5 || true; exit 1; }
helm dependency build "$chart" >/dev/null
kubectl create namespace shop >/dev/null; kubectl create namespace egress >/dev/null
curlbox=curlimages/curl:8.17.0
kubectl -n shop create deployment checkout --image=$curlbox -- sleep 3600 >/dev/null
kubectl -n shop create deployment mailer --image=$curlbox -- sleep 3600 >/dev/null
kubectl run stranger --image=$curlbox --restart=Never --command -- sleep 3600 >/dev/null   # not in a closed namespace
kubectl -n shop rollout status deployment/checkout --timeout=180s >/dev/null; kubectl -n shop rollout status deployment/mailer --timeout=180s >/dev/null
kubectl wait --for=condition=Ready pod/stranger --timeout=180s >/dev/null
app() { kubectl -n shop exec "deploy/$1" -- curl -s -o /dev/null --max-time 15 -w '%{http_code}/%{http_connect}' "${@:2}" 2>/dev/null || true; }
P=http://egress-proxy.egress.svc:4750
want() { # <expected> <app> <curl arguments>
  local got i; for i in 1 2 3 4 5; do got="$(app "${@:2}")"; [ "$got" = "$1" ] && return; sleep 3; done; fail "$2 ${*:3}: got $got, want $1"
}
want 200/000 checkout https://example.com/
up() { helm upgrade --install rtest "$chart" -n egress -f "$chart/ci/default-values.yaml" --set 'smokescreen.onlyWayOut.namespaces={shop}' --set 'smokescreen.allowedDomains={example.com,no-such-name.example.com}' --wait --timeout 10m "$@" >/dev/null; }
up
imgs="$(kubectl -n egress get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"; echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
kubectl -n egress rollout status ds/egress-log --timeout=120s >/dev/null
sleep 12   # one round of addresses
want 000/000 checkout https://example.com/
echo "the namespace is closed"

# exact numbers: every request below is one line in the log
many() { # <app> <count> <url>
  kubectl -n shop exec "deploy/$1" -- sh -c "i=0; while [ \$i -lt $2 ]; do curl -s -o /dev/null --max-time 15 -x $P $3; i=\$((i+1)); done; true"
}
many checkout 7 https://example.com/
many checkout 3 http://example.com/
many checkout 4 https://github.com/
many checkout 2 http://169.254.169.254/latest/meta-data
many checkout 1 https://no-such-name.example.com/
many mailer 25 https://github.com/
kubectl exec stranger -- curl -s -o /dev/null --max-time 15 -x $P https://github.com/ || true
ip="$(kubectl get pod stranger -o jsonpath='{.status.podIP}')"

pass="$(kubectl -n egress get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
G=http://127.0.0.1:13000
forward() {
  [ -z "$pf" ] || { kill "$pf" 2>/dev/null; wait "$pf" 2>/dev/null; } || true
  kubectl -n egress port-forward svc/rtest-grafana 13000:3000 >/dev/null 2>&1 & pf=$!
  for _ in $(seq 30); do curl -fsS "$G/api/health" >/dev/null 2>&1 && return; sleep 2; done; fail "Grafana not reachable"
}
check() { python3 - "$G" "$pass" "$ip" <<'P' || fail "the dashboard is wrong"
import base64, json, sys, time, urllib.parse as p, urllib.request as u
g, pw, ip = sys.argv[1:]
def get(path):
    return json.load(u.urlopen(u.Request(g + path, headers={"Authorization": "Basic " + base64.b64encode(f"admin:{pw}".encode()).decode()}), timeout=30))
panels = {x["title"]: x for x in get("/api/dashboards/uid/egress")["dashboard"]["panels"]}
def ask(title, client=""):
    q = panels[title]["targets"][0]["expr"].replace("${client}", client).replace("$__range", "1h").replace("$__auto", "1h")
    path = "query" if "line_format" not in q else "query_range"
    return get(f"/api/datasources/proxy/uid/egress/loki/api/v1/{path}?" + p.urlencode({"query": q}))["data"]["result"]
def rows(title, *keys, **k): return {tuple(s["metric"].get(x) for x in keys): int(s["value"][1]) for s in ask(title, **k)}
calls = {("shop/checkout", "example.com", "443"): 7, ("shop/checkout", "example.com", "80"): 3, ("shop/checkout", "no-such-name.example.com", "443"): 1}
refused = {("shop/checkout", "github.com", "443"): 4, ("shop/checkout", "169.254.169.254", "80"): 2, ("shop/mailer", "github.com", "443"): 25, (ip, "github.com", "443"): 1}
for i in range(20):
    a, r = rows("Who calls what", "client", "host", "port"), rows("Refused", "client", "host", "port")
    if (a, r) == (calls, refused): break
    time.sleep(3)
print(" ", a); print(" ", r)
assert (a, r) == (calls, refused)
assert all(s["metric"].get("reason") for s in ask("Refused")), "no reason"
one = lambda t: int(ask(t)[0]["value"][1])
assert (one("Refused requests"), one("Names reached"), one("Apps")) == (32, 1, 3), "stats"
assert {k[0] for k in rows("Refused", "client", client="MAIL")} == {"shop/mailer"}, "the filter"
assert rows("Requests", "outcome") == {("allowed",): 10, ("refused",): 32, ("failed",): 1}, rows("Requests", "outcome")
assert any("shop/checkout (checkout-" in v[1] for s in ask("Refused and failed, newest first") for v in s["values"]), "the log has no pod name"
P
}
forward; check
echo "every request has its app and is counted once"

firing() { curl -fsS -u "admin:$pass" "$G/api/prometheus/grafana/api/v1/rules" | python3 -c '
import json,sys
print(*sorted(a["labels"].get("client","?")+"="+a["state"] for g in json.load(sys.stdin)["data"]["groups"] for r in g["rules"] for a in r.get("alerts",[]) if a["state"] in ("Alerting","firing")))'; }
for _ in $(seq 30); do f="$(firing)"; [ -n "$f" ] && break; sleep 5; done
echo "  alert: $f"
[[ "$f" == shop/mailer=* && "$f" != *" "* ]] || fail "the alert is for the wrong apps"

kubectl -n egress delete pod -l app.kubernetes.io/name=vector --wait >/dev/null
kubectl -n egress delete pod -l app.kubernetes.io/name=loki --wait >/dev/null
kubectl -n egress rollout status ds/egress-log --timeout=120s >/dev/null
kubectl -n egress rollout status statefulset/egress-loki --timeout=180s >/dev/null
sleep 20; check >/dev/null
echo "nothing lost and nothing counted twice after new pods"

loki="$(kubectl -n egress get svc egress-loki -o jsonpath='{.spec.clusterIP}')"
kubectl -n egress run probe --image=$curlbox --restart=Never --command -- curl -fsS --max-time 8 "http://$loki:3100/ready" >/dev/null
kubectl -n egress wait --for=jsonpath='{.status.phase}'=Succeeded pod/probe --timeout=90s >/dev/null || fail "a pod next to it cannot reach Loki"
if kubectl exec stranger -- curl -fsS --max-time 8 "http://$loki:3100/ready" >/dev/null 2>&1; then fail "a pod in another namespace reaches Loki"; fi
if [ -n "${SHOT:-}" ]; then echo "$pass" > "$SHOT"; fi
echo "egress-stack: one way out, each request with its app, an alert, nothing lost or counted twice: ok"
