#!/usr/bin/env bash
# linkace gate, on the current kind cluster. Usage: gate-linkace.sh [chart folder]. Passes when:
#   - the setup pages are closed from the first answer on, and strangers see nothing,
#   - the generated password opens the admin's account, a wrong one does not,
#   - a link and the account survive a restart and an upgrade to an own address with TLS,
#   - LinkAce refuses hosts other than its own, and the pod stays ready.
set -euo pipefail
chart="${1:-quench/linkace}"; W=http://localhost:18080; mail=gate@quench-works.com; tmp="$(mktemp -d)"; pf=""; tls=()
fail() { echo "::error::$*"; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
req() { curl -s "${tls[@]}" -o "$tmp/r" -w '%{http_code} %{url_effective}' "$@"; }   # prints: status, last address
up() {
  stop; kubectl rollout status deployment/rtest-linkace --timeout=300s >/dev/null
  kubectl port-forward svc/rtest-linkace 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/_health" 2>/dev/null || fail "no answer"
}
form() {   # form <page> <target> <fields...>: posts a form of LinkAce as a browser does
  local page="$1" to="$2" t; shift 2; req -b "$tmp/jar" -c "$tmp/jar" "$W$page" >/dev/null
  t="$(sed -n 's/.*name="_token" value="\([^"]*\)".*/\1/p' "$tmp/r" | sed -n 1p)"; [ -n "$t" ] || fail "no form on $page: $(head -c 300 "$tmp/r")"
  req -L -b "$tmp/jar" -c "$tmp/jar" --data-urlencode "_token=$t" "$@" "$W$to"
}
signin() { rm -f "$tmp/jar"; form /login /login --data-urlencode "email=$mail" --data-urlencode "password=$1"; }
kept() { [ "$(signin "$pw")" = "200 $W/dashboard" ] || fail "sign-in $1"; [ "$(req -b "$tmp/jar" "$W/links")" = "200 $W/links" ] && grep -F "quench-works.com/gate" "$tmp/r" >/dev/null || fail "the link is gone $1"; }

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --set appURL=$W --wait --timeout 8m >/dev/null; up
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
for p in /setup/start /setup/account /setup/database /links; do r="$(req -L "$W$p")"; [ "$r" = "200 $W/login" ] || fail "$p is open: $r"; done
pw="$(kubectl get secret rtest-linkace -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
[ "$(signin wrong-password-1)" = "200 $W/login" ] || fail "a wrong password was not refused"
[ "$(signin "$pw")" = "200 $W/dashboard" ] || fail "the admin cannot sign in: $(head -c 300 "$tmp/r")"
r="$(form /links/create /links --data-urlencode "url=https://quench-works.com/gate" --data-urlencode "title=Gate" --data visibility=1)"
[[ "$r" == "200 $W/links/"* ]] || fail "save a link: $r"
echo "sign-in and a link: ok"
r="$(req -H 'Host: evil.example.com' "$W/login")"; [ "${r%% *}" = 400 ] || fail "another host is answered: $r"
sleep 25; [ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].status.containerStatuses[0].ready} {.items[0].status.containerStatuses[0].restartCount}')" = "true 0" ] || fail "the pod does not stay ready"
echo "own host only: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; kept "after a restart"
echo "restart: ok"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set appURL=https://rtest-linkace:18080 --wait --timeout 8m >/dev/null
kubectl get secret rtest-linkace-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"
W=https://rtest-linkace:18080; tls=(--cacert "$tmp/ca.crt" --resolve rtest-linkace:18080:127.0.0.1); up; kept "after the upgrade"
req -c "$tmp/jar2" "$W/login" >/dev/null; [ "$(grep -c $'\tTRUE\t[0-9]*\tlaravel_session' "$tmp/jar2")" = 1 ] || fail "the session cookie is not marked secure: $(cat "$tmp/jar2")"
! curl -fsS -o /dev/null http://localhost:18080/_health 2>/dev/null || fail "plain HTTP still answers with tls.enabled"
echo "own address with TLS: ok"
echo "linkace gate passed"
