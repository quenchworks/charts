#!/usr/bin/env bash
# solidtime gate, on the current kind cluster. Usage: gate-solidtime.sh [chart folder]. Passes when:
#   - sign-up is closed, the generated password opens the admin's account and a wrong one does not,
#   - two billable hours, sent through the API, come back from the report, and the queue worker adds them to the project,
#   - they and the API token survive a restart of Solidtime and PostgreSQL, and an upgrade to an own address with TLS,
#   - Solidtime refuses hosts other than its own, and an uninstall keeps the volume and the Secret.
set -euo pipefail
chart="${1:-quench/solidtime}"; W=http://localhost:18080; mail=gate@quench-works.com; tmp="$(mktemp -d)"; pf=""; tls=(); token=""
fail() { echo "::error::$*"; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
up() {
  stop; kubectl rollout status deployment/rtest-solidtime --timeout=420s >/dev/null
  kubectl port-forward svc/rtest-solidtime 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/health-check/debug" 2>/dev/null || fail "no answer, or no database"
}
# api <method> <path> [json]: with the API token when there is one, else as a browser does. Prints the status, body in $tmp/r
api() {
  local h=(-H "Accept: application/json" -H "Content-Type: application/json") x
  if [ -n "$token" ]; then h+=(-H "Authorization: Bearer $token"); else
    x="$(awk '$6=="XSRF-TOKEN"{print $7}' "$tmp/jar" 2>/dev/null | python3 -c 'import sys,urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))')"
    h+=(-b "$tmp/jar" -c "$tmp/jar" -H "X-XSRF-TOKEN: $x")
  fi
  curl -s "${tls[@]}" "${h[@]}" -o "$tmp/r" -w '%{http_code}' -X "$1" ${3:+--data "$3"} "$W$2"
}
ok() { local c; c="$(api "$@")"; [[ "$c" == 2* ]] || fail "$1 $2: $c $(head -c 400 "$tmp/r")"; }
signin() { token=""; rm -f "$tmp/jar"; touch "$tmp/jar"; api GET /login >/dev/null; api POST /login "{\"email\":\"$mail\",\"password\":\"$1\"}"; }
kept() {
  [ "$(signin "$pw")" = 200 ] || fail "sign-in $1: $(head -c 300 "$tmp/r")"
  token="$saved"; ok GET "$org/time-entries/aggregate?start=2026-01-05T00:00:00Z&end=2026-01-06T00:00:00Z"
  [ "$(jq -c '[.data.seconds,.data.cost]' "$tmp/r")" = "[7200,24000]" ] || fail "the report $1: $(cat "$tmp/r")"
}

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --set appURL=$W --wait --timeout 10m >/dev/null; up
[ "$(kubectl get pod -l app.kubernetes.io/name=solidtime -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(kubectl get secret rtest-solidtime -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
[ "$(signin wrong-password-1)" = 422 ] || fail "a wrong password was not refused"
api POST /register "{\"name\":\"Eve\",\"email\":\"eve@quench-works.com\",\"password\":\"$pw\",\"password_confirmation\":\"$pw\",\"terms\":true}" >/dev/null
token=""; rm -f "$tmp/jar"; touch "$tmp/jar"; api GET /login >/dev/null
[ "$(api POST /login "{\"email\":\"eve@quench-works.com\",\"password\":\"$pw\"}")" = 422 ] || fail "a stranger could sign up"
[ "$(signin "$pw")" = 200 ] || fail "the admin cannot sign in: $(head -c 300 "$tmp/r")"
# the page of the web app hands out the cookie for the API
ok GET /dashboard; ok POST /api/v1/users/me/api-tokens '{"name":"gate"}'; saved="$(jq -r .data.access_token "$tmp/r")"; [ ${#saved} -gt 100 ] || fail "no API token"
token="$saved"; ok GET /api/v1/users/me/memberships
member="$(jq -r '.data[0].id' "$tmp/r")"; org="/api/v1/organizations/$(jq -r '.data[0].organization.id' "$tmp/r")"
ok POST "$org/projects" '{"name":"Gate","color":"#ef5350","is_billable":true,"billable_rate":12000,"client_id":null}'; project="$(jq -r .data.id "$tmp/r")"
ok POST "$org/time-entries" "{\"member_id\":\"$member\",\"project_id\":\"$project\",\"start\":\"2026-01-05T08:00:00Z\",\"end\":\"2026-01-05T10:00:00Z\",\"billable\":true,\"description\":\"gate\"}"
kept "after the install"
for _ in $(seq 30); do ok GET "$org/projects"; spent="$(jq '.data[0].spent_time' "$tmp/r")"; [ "$spent" = 7200 ] && break; sleep 2; done
[ "$spent" = 7200 ] || fail "the queue worker did not add the hours: $spent"
echo "sign-in, closed sign-up, two hours in the report: ok"
c="$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example.com' "$W/login")"; [ "$c" = 400 ] || fail "another host is answered: $c"
sleep 25; [ "$(kubectl get pod -l app.kubernetes.io/name=solidtime -o jsonpath='{.items[0].status.containerStatuses[0].ready} {.items[0].status.containerStatuses[0].restartCount}')" = "true 0" ] || fail "the pod does not stay ready"
echo "own host only: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; kept "after a restart"
echo "restart with PostgreSQL: ok"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set appURL=https://rtest-solidtime:18080 --wait --timeout 10m >/dev/null
kubectl get secret rtest-solidtime-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"
W=https://rtest-solidtime:18080; tls=(--cacert "$tmp/ca.crt" --resolve rtest-solidtime:18080:127.0.0.1); up; kept "after the upgrade"
awk '$6 ~ /session/ && $4=="TRUE"{n=1} END{exit !n}' "$tmp/jar" || fail "the session cookie is not marked secure: $(cut -f1-6 "$tmp/jar")"
! curl -fsS -o /dev/null http://localhost:18080/health-check/up 2>/dev/null || fail "plain HTTP still answers with tls.enabled"
echo "own address with TLS: ok"
stop; helm uninstall rtest --wait >/dev/null
kubectl get pvc/rtest-solidtime secret/rtest-solidtime >/dev/null || fail "the uninstall took the volume or the Secret"
echo "uninstall keeps the data: ok"
echo "solidtime gate passed"
