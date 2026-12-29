#!/usr/bin/env bash
# dagu gate, on the current kind cluster. Usage: gate-dagu.sh [chart folder]. Passes when:
#   - the setup API is closed from the first answer on, strangers see nothing, and the generated password works,
#   - a workflow from the values runs on its schedule, and one made over the API runs when it is started,
#   - account, workflow and history survive a restart and an upgrade to TLS with other workflows in the values,
#   - a stopping pod waits for a running workflow when drainSeconds is set.
set -euo pipefail
chart="${1:-quench/dagu}"; W=http://localhost:18080; tmp="$(mktemp -d)"; pf=""; tls=(); auth=()
fail() { echo "::error::$*"; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
req() { curl -s "${tls[@]}" "${auth[@]}" -H 'Content-Type: application/json' -o "$tmp/r" -w '%{http_code}' "${@:2}" "$W/api/v1$1"; }
want() { local w="$1" c; shift; c="$(req "$@")"; [ "$c" = "$w" ] || fail "$c instead of $w for $1: $(head -c 300 "$tmp/r")"; }
up() {
  stop; kubectl rollout status deployment/rtest-dagu --timeout=300s >/dev/null
  kubectl port-forward svc/rtest-dagu 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/api/v1/health" 2>/dev/null || fail "no answer"
}
signin() { auth=(); want "$1" /auth/login -d "{\"username\":\"admin\",\"password\":\"$2\"}"; }
session() { signin 200 "$pw"; auth=(-H "Authorization: Bearer $(jq -r .token "$tmp/r")"); }
ran() {   # ran <workflow> <seconds>: its latest run succeeded
  for _ in $(seq 1 "$2"); do req "/dag-runs/$1/latest" >/dev/null; [ "$(jq -r '.dagRunDetails.statusLabel // empty' "$tmp/r" 2>/dev/null)" = succeeded ] && return; sleep 1; done
  fail "$1 did not succeed: $(head -c 400 "$tmp/r")"
}
create() { want 201 /dags -d "$(jq -n --arg n "$1" --arg s "$2" '{name: $n, spec: $s}')"; }

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null; up
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(kubectl get secret rtest-dagu -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
c="$(req /auth/setup -d '{"username":"evil","password":"Evil-Dagu-2026"}')"; [ "$c" -ge 400 ] || fail "the setup API is open: $c"
want 401 /dags; signin 401 wrong-password-1; session
echo "sign-in: ok"
create made-by-hand $'steps:\n  - name: one\n    command: hostname\n'
want 200 /dags/made-by-hand/start -d '{}'; ran made-by-hand 60; ran from-values 130
echo "a workflow and a schedule: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; session; ran made-by-hand 1
echo "restart: ok"
cat >"$tmp/v.yaml" <<'Y'
tls: { enabled: true }
drainSeconds: 60
workflows:
  second: |
    steps:
      - name: wait
        command: sleep 20
Y
helm upgrade rtest "$chart" -f "$tmp/v.yaml" --wait --timeout 8m >/dev/null
kubectl get secret rtest-dagu-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"
W=https://rtest-dagu:18080; tls=(--cacert "$tmp/ca.crt" --resolve rtest-dagu:18080:127.0.0.1); up; session; ran made-by-hand 1
! curl -fsS -o /dev/null http://localhost:18080/api/v1/health 2>/dev/null || fail "plain HTTP still answers with tls.enabled"
echo "upgrade with TLS: ok"
want 200 /dags/second/start -d '{}'; sleep 4
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait --timeout=120s >/dev/null; up; session; ran second 1
echo "a stop waits for the running workflow: ok"
echo "dagu gate passed"
