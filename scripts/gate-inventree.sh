#!/usr/bin/env bash
# Install gate for the InvenTree chart: gate-inventree.sh <chart dir>. Extra helm arguments in EXTRA.
set -euo pipefail
C="$1"; B=http://127.0.0.1:8080; PW='Quench-CI-InvenTree-2026!'
# shellcheck disable=SC2086
helm install rtest "$C" -f "$C/ci/default-values.yaml" --set site.url=$B ${EXTRA:-} --wait --timeout 20m
fwd() { kubectl port-forward svc/rtest-inventree 8080:8080 >/tmp/pf.log 2>&1 & local pf=$!; sleep 3; local rc=0; "$@" || rc=$?; kill $pf 2>/dev/null || true; return $rc; }
die() { echo "$1"; return 1; }
code() { curl -s -o /tmp/body -w '%{http_code}' "$@"; }
up() { for _ in $(seq 1 90); do [ "$(code "$B/api/system/health/")" = 200 ] && return 0; sleep 2; done; die "the health check never answered"; }
# as the web client does: 1.8 has password sign-in for API clients off in a new installation. A token is shown once per name
token() {
  local j; j=$(mktemp)
  curl -s -o /dev/null -c "$j" "$B/api/auth/v1/config"
  curl -s -o /dev/null -b "$j" -c "$j" -H "X-CSRFToken: $(awk '$6 == "csrftoken" { print $7 }' "$j")" -H "Referer: $B/" -H 'Content-Type: application/json' \
    -d "{\"username\":\"admin\",\"password\":\"$1\"}" "$B/api/auth/v1/auth/login"
  curl -s -b "$j" "$B/api/user/token/?name=gate-$RANDOM$RANDOM" | jq -r '.token // empty'
}
api() { curl -s -H "Authorization: Token $T" -H 'Content-Type: application/json' -H 'Accept: application/json' "$@"; }

created() {
  up || return 1
  js=$(curl -s "$B/web/" | sed -n 's/.*src="\(\/static\/web\/[^"]*\.js\)".*/\1/p' | sed -n 1p)
  [ -n "$js" ] && [ "$(code "$B$js")" = 200 ] || die "static files not served ($js)" || return 1
  [ -z "$(token wrong-password-1)" ] || die "a wrong password got a token" || return 1
  T=$(token "$PW"); [ -n "$T" ] || die "the admin got no token" || return 1
  [ "$(code -H 'Host: other.example.com' "$B/api/")" = 400 ] || die "a foreign host name was accepted" || return 1
  for _ in $(seq 1 60); do [ "$(api "$B/api/" | jq -r .worker_running)" = true ] && break; sleep 3; done
  [ "$(api "$B/api/" | jq -r .worker_running)" = true ] || die "the worker never reported in" || return 1
  L=$(api -d '{"name":"Gate shelf","description":"gate"}' "$B/api/stock/location/" | jq -r '.pk // empty'); [ -n "$L" ] || die "no stock location" || return 1
  t=$(api "$B/api/report/template/?model_type=stocklocation" | jq -r '.[0].pk // empty'); [ -n "$t" ] || die "no report template" || return 1
  o=$(api -d "{\"template\":$t,\"items\":[$L]}" "$B/api/report/print/" | jq -r '.pk // empty'); [ -n "$o" ] || die "no report was started" || return 1
  for _ in $(seq 1 60); do f=$(api "$B/api/data-output/$o/" | jq -r 'select(.complete) | .output // empty'); [ -n "$f" ] && break; sleep 2; done
  [ -n "$f" ] || die "the worker made no report: $(api "$B/api/data-output/$o/")" || return 1
  f="/media/${f#*/media/}"; echo "$L $f" > /tmp/gate-inventree
  file "$f"
}
# file <path>: an uploaded file is for signed-in users only, and it is a download
file() {
  [ "$(code "$B$1")" = 401 ] || die "a stranger got $1" || return 1
  [ "$(code -H "Authorization: Token $T" -D /tmp/head "$B$1")" = 200 ] || die "the admin did not get $1: $(head -c 300 /tmp/body)" || return 1
  [ "$(head -c 5 /tmp/body)" = '%PDF-' ] || die "$1 is not a PDF" || return 1
  grep -i '^content-disposition: attachment' /tmp/head >/dev/null || die "$1 is not sent as a download" || return 1
}
kept() {
  up || return 1
  T=$(token "$PW"); [ -n "$T" ] || die "the admin password changed" || return 1
  read -r L f < /tmp/gate-inventree
  [ "$(api "$B/api/stock/location/$L/" | jq -r .name)" = "Gate shelf" ] || die "the stock location is gone" || return 1
  file "$f"
}
fwd created
# database, volume and Secret survive a restart of every Pod, and the init container runs again cleanly
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait=true
kubectl rollout status statefulset --timeout=600s -l app.kubernetes.io/instance=rtest
kubectl rollout status deployment/rtest-inventree --timeout=900s
kubectl rollout status deployment/rtest-inventree-worker --timeout=600s
fwd kept
echo "inventree: static files, wrong password and foreign host refused, a PDF report by the worker, uploaded files only after sign-in, data kept across a restart of every Pod: ok"
