#!/usr/bin/env bash
# victoria-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - a line written by a pod is found in VictoriaLogs, under that pod's name and with the time it was written,
#   - Grafana, through its data source, finds node, Kubernetes object and container metrics,
#   - the line is still there after VictoriaLogs restarts.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/victoria-stack busybox=ghcr.io/quenchworks/images/busybox:1.38.0
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 6 ] || fail "expected six images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

word="gate$RANDOM$RANDOM"
kubectl run writer --image="$busybox" --restart=Never --command -- busybox sh -c "echo hello $word; busybox sleep 3600"
kubectl wait --for=condition=Ready pod/writer --timeout=120s
wrote="$(kubectl logs writer --timestamps | cut -c1-19)"

pf=""
trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true' EXIT
forward() { # <service> <local port> <port>
  [ -z "$pf" ] || kill "$pf" 2>/dev/null || true
  : > /tmp/pf.log; kubectl port-forward "svc/$1" "$2:$3" >/tmp/pf.log 2>&1 & pf=$!
  for _ in $(seq 30); do grep -q 'Forwarding from' /tmp/pf.log && return 0; sleep 1; done
  fail "no port-forward to $1"
}
find_line() {
  hit=""
  for _ in $(seq 40); do
    hit="$(curl -sS http://127.0.0.1:19428/select/logsql/query --data-urlencode "query=$word namespace:=default pod:=writer container:=writer stream:=stdout" || true)"
    [ -z "$hit" ] || return 0
    sleep 3
  done
  return 1
}
forward rtest-victorialogs 19428 9428
find_line || { kubectl logs daemonset/rtest-vector --tail=20; fail "the line is not in VictoriaLogs"; }
echo "$hit"
[ "$(jq -rs '.[0]._msg' <<<"$hit")" = "hello $word" ] || fail "the message is not the line that was written"
[ "$(jq -rs '.[0]._time[:19]' <<<"$hit")" = "$wrote" ] || fail "the time is not the time of writing, $wrote"

pass="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
forward rtest-grafana 13000 3000
for q in 'count(node_cpu_seconds_total)' 'kube_pod_info{pod="writer"}' 'count(container_memory_working_set_bytes)'; do
  n=0
  for _ in $(seq 40); do
    n="$(curl -sS -u "admin:$pass" -G http://127.0.0.1:13000/api/datasources/proxy/uid/metrics/api/v1/query --data-urlencode "query=$q" | jq '.data.result | length' || echo 0)"
    [ "${n:-0}" -gt 0 ] && break
    sleep 4
  done
  [ "${n:-0}" -gt 0 ] || fail "Grafana finds nothing for $q"
  echo "ok: $q"
done
n="$(curl -sS -u "admin:$pass" 'http://127.0.0.1:13000/api/search?type=dash-db' | jq length)"
[ "$n" = 4 ] || fail "expected four dashboards, got $n"

kubectl rollout restart statefulset/rtest-victorialogs
kubectl rollout status statefulset/rtest-victorialogs --timeout=180s
forward rtest-victorialogs 19428 9428
find_line || fail "the line did not survive a restart"
echo "victoria-stack: log line found and kept over a restart, metrics and dashboards in Grafana: ok"
