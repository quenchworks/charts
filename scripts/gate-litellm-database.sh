#!/usr/bin/env bash
# litellm with a PostgreSQL, on the current kind cluster: a virtual key made in the proxy is still accepted
# after the pod is replaced, and an unknown key gets 401.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/litellm
fail() { echo "::error::$1"; exit 1; }

helm dependency build quench/postgresql >/dev/null
helm install pg quench/postgresql --set auth.password=gate-password --set auth.database=litellm --wait --timeout 8m
kubectl create secret generic litellm-db \
  --from-literal=DATABASE_URL=postgresql://postgres:gate-password@pg-postgresql:5432/litellm
helm install db "$chart" -f "$chart/ci/default-values.yaml" --set database.existingSecret=litellm-db --wait --timeout 10m
master="$(kubectl get secret db-litellm-master-key -o jsonpath='{.data.master-key}' | base64 -d)"

pf=""
stop() { [ -z "$pf" ] || kill "$pf" 2>/dev/null || true; pf=""; }
trap stop EXIT
forward() {
  stop; : > /tmp/pf-db.log
  kubectl port-forward deployment/db-litellm 14000:4000 >/tmp/pf-db.log 2>&1 & pf=$!
  for _ in $(seq 30); do grep -q 'Forwarding from' /tmp/pf-db.log && return 0; sleep 1; done
  fail "no port-forward to the proxy"
}
status() { curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $1" http://127.0.0.1:14000/v1/models; }

forward
key="$(curl -fsS -X POST http://127.0.0.1:14000/key/generate -H "Authorization: Bearer $master" \
  -H 'Content-Type: application/json' -d '{"key_alias": "gate"}' | sed -E 's/.*"key": ?"(sk-[^"]+)".*/\1/')"
case "$key" in sk-*) ;; *) fail "no virtual key" ;; esac
[ "$(status "$key")" = 200 ] || fail "the new key is not accepted"

kubectl rollout restart deployment/db-litellm
kubectl rollout status deployment/db-litellm --timeout=600s
forward
s="$(status "$key")"; [ "$s" = 200 ] || fail "after a restart the key gets HTTP $s"
s="$(status sk-not-a-key)"; [ "$s" = 401 ] || fail "an unknown key gets HTTP $s, want 401"
[ "$(kubectl get pods -l app.kubernetes.io/instance=db -o jsonpath='{.items[*].status.containerStatuses[*].restartCount}' | tr -d '0 ')" = "" ] || fail "the proxy container restarted"
echo "litellm with PostgreSQL: a virtual key survives a restart, an unknown key gets 401: ok"
