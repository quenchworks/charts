#!/usr/bin/env bash
# espocrm gate, on the current kind cluster. Usage: gate-espocrm.sh [chart folder]. Passes when:
#   - there is no web installer, a visitor gets nothing, and the generated password opens the admin's account,
#   - a contact and a file come back after the install, a restart with PostgreSQL, an upgrade to an own address with TLS,
#     and an uninstall with a new install,
#   - a scheduled job has run.
set -euo pipefail
chart="${1:-quench/espocrm}"; W=http://localhost:18080; tmp="$(mktemp -d)"; pf=""; tls=()
fail() { echo "::error::$*"; kubectl logs deployment/rtest-espocrm --tail=40 2>/dev/null || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
up() {
  stop; kubectl rollout status deployment/rtest-espocrm --timeout=420s >/dev/null
  kubectl port-forward svc/rtest-espocrm 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/" 2>/dev/null || fail "no answer"
}
# api <password> <method> <path> [json]: prints the status, body in $tmp/r
api() { curl -s "${tls[@]}" ${1:+-u "admin:$1"} -H "Content-Type: application/json" -o "$tmp/r" -w '%{http_code}' -X "$2" ${4:+--data "$4"} "$W/api/v1/$3"; }
ok() { local c; c="$(api "$pw" "$@")"; [ "$c" = 200 ] || fail "$1 $2: $c $(head -c 400 "$tmp/r")"; }
kept() {
  ok GET "Contact/$contact"; [ "$(jq -r .name "$tmp/r")" = "Gate Keeper" ] || fail "the contact $1: $(head -c 400 "$tmp/r")"
  ok GET "Attachment/file/$file"; [ "$(cat "$tmp/r")" = "gate offer" ] || fail "the file $1: $(head -c 200 "$tmp/r")"
  echo "$1: ok"
}
inst() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" "$@" --wait --timeout 10m >/dev/null; up; }

inst
[ "$(kubectl get pod -l app.kubernetes.io/name=espocrm -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(kubectl get secret rtest-espocrm -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$W/install/")" = 404 ] || fail "a web installer answers"
[ "$(api "" GET Contact)" = 401 ] || fail "a visitor reads contacts"
[ "$(api wrong-password-1 GET App/user)" = 401 ] || fail "a wrong password was not refused"
ok GET App/user; [ "$(jq -r '.user.type+" "+.settings.timeZone' "$tmp/r")" = "admin Europe/Berlin" ] || fail "the admin or the settings: $(head -c 400 "$tmp/r")"
ok POST Contact '{"firstName":"Gate","lastName":"Keeper","emailAddress":"gate@quench-works.com"}'; contact="$(jq -r .id "$tmp/r")"
ok POST Attachment "{\"name\":\"offer.txt\",\"type\":\"text/plain\",\"role\":\"Attachment\",\"relatedType\":\"Document\",\"field\":\"file\",\"file\":\"data:text/plain;base64,$(printf 'gate offer' | base64)\"}"
file="$(jq -r .id "$tmp/r")"; ok POST Document "{\"name\":\"Offer\",\"fileId\":\"$file\",\"status\":\"Active\",\"publishDate\":\"2026-12-30\"}"
kept "sign-in, a contact and a file"
n=0; for _ in $(seq 60); do
  ok GET 'Job?maxSize=5&where%5B0%5D%5Btype%5D=equals&where%5B0%5D%5Battribute%5D=status&where%5B0%5D%5Bvalue%5D=Success'
  n="$(jq '.list|length' "$tmp/r")"; [ "$n" -gt 0 ] && break; sleep 3
done; [ "$n" -gt 0 ] || fail "no scheduled job has run"
[ "$(kubectl get pod -l app.kubernetes.io/name=espocrm -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}')" = 0 ] || fail "the pod restarted"
echo "scheduled jobs: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; kept "restart with PostgreSQL"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set siteUrl=https://rtest-espocrm:18080 --wait --timeout 10m >/dev/null
kubectl get secret rtest-espocrm-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"
W=https://rtest-espocrm:18080; tls=(--cacert "$tmp/ca.crt" --resolve rtest-espocrm:18080:127.0.0.1); up; kept "own address with TLS"
ok GET App/user; [ "$(jq -r .settings.siteUrl "$tmp/r")" = "$W" ] || fail "siteUrl did not change: $(jq -r .settings.siteUrl "$tmp/r")"
if curl -fsS -o /dev/null http://localhost:18080/ 2>/dev/null; then fail "plain HTTP still answers with tls.enabled"; fi
stop; helm uninstall rtest --wait >/dev/null
W=http://localhost:18080; tls=(); inst
[ "$(kubectl get secret rtest-espocrm -o jsonpath='{.data.admin-password}' | base64 -d)" = "$pw" ] || fail "a new password after the new install"
kept "uninstall and a new install"
echo "espocrm gate passed"
