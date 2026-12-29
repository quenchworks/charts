#!/usr/bin/env bash
# lubelogger gate, on the current kind cluster. Usage: gate-lubelogger.sh [chart folder]. Passes when:
#   - a new installation refuses strangers and takes the generated password, also after settings were saved in LubeLogger,
#   - a new auth.password replaces the old one,
#   - a vehicle survives an upgrade and a restart, and the pod stays ready,
#   - an upgrade from chart 1.0 keeps the login that somebody made in LubeLogger, or none,
#   - auth.password then closes an open server whose own settings say "no login".
set -euo pipefail
chart="${1:-quench/lubelogger}"; W=http://127.0.0.1:18080; tmp="$(mktemp -d)"; pf=""
fail() { echo "::error::$*"; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
# up <release>: waits for the rollout and opens a way to the server
up() {
  stop; kubectl rollout status "deployment/$1-lubelogger" --timeout=300s >/dev/null
  kubectl port-forward "svc/$1-lubelogger" 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/health" 2>/dev/null || fail "no answer from $1"
}
code() { curl -s -o "$tmp/r" -w '%{http_code}' "$@"; }
want() { local w="$1" c; shift; c="$(code "$@")"; [ "$c" = "$w" ] || fail "$c instead of $w for ${*: -1}: $(head -c 300 "$tmp/r")"; }
steady() { [ "$(kubectl get pod -l "app.kubernetes.io/instance=$1" -o jsonpath='{.items[0].status.containerStatuses[0].ready} {.items[0].status.containerStatuses[0].restartCount}')" = "true 0" ] || fail "the pod of $1 does not stay ready"; }

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null; up rtest
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(kubectl get secret rtest-lubelogger -o jsonpath='{.data.password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
want 401 $W/api/vehicles; want 401 -u admin:wrong $W/api/vehicles; want 302 $W/Home
want 200 -u "admin:$pw" $W/api/whoami; jq -e '.isRoot == "True"' "$tmp/r" >/dev/null || fail "not the root user: $(cat "$tmp/r")"
want 200 -u "admin:$pw" $W/api/version; grep -F "\"$(awk '/^appVersion:/{gsub(/"/,"",$2); print $2; exit}' "$chart/Chart.yaml")\"" "$tmp/r" >/dev/null || fail "version: $(cat "$tmp/r")"
want 200 -u "admin:$pw" -H 'content-type: application/json' -d '{"Year":"2019","Make":"Quenchmobile","Model":"Gate","Identifier":"LicensePlate","LicensePlate":"QW-GATE","FuelType":"Gasoline"}' $W/api/vehicles/add
want 200 -c "$tmp/jar" --data-urlencode 'credentials[UserName]=admin' --data-urlencode "credentials[Password]=$pw" $W/Login/Login
want 200 -b "$tmp/jar" -L $W/Home; grep -i '<html' "$tmp/r" >/dev/null || fail "no page after the sign-in"
want 200 -b "$tmp/jar" -d 'userConfig[UseDarkMode]=true' $W/Home/WriteToSettings; grep -i true "$tmp/r" >/dev/null || fail "settings are not saved: $(cat "$tmp/r")"
want 401 $W/api/vehicles; want 200 -u "admin:$pw" $W/api/vehicles
echo "a new installation: ok"

helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null; up rtest
want 200 -u "admin:$pw" $W/api/vehicles
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set auth.password=Another-Pass-2026 --wait --timeout 8m >/dev/null; up rtest
want 401 -u "admin:$pw" $W/api/vehicles
want 200 -u admin:Another-Pass-2026 $W/api/vehicles; grep Quenchmobile "$tmp/r" >/dev/null || fail "the vehicle is gone after the upgrade"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait=true >/dev/null; up rtest
want 200 -u admin:Another-Pass-2026 $W/api/vehicles; grep Quenchmobile "$tmp/r" >/dev/null || fail "the vehicle is gone after a restart"
sleep 45; steady rtest
stop; helm uninstall rtest --wait >/dev/null
echo "upgrade, new password, restart: ok"

old() { helm install "$1" oci://ghcr.io/quenchworks/charts/lubelogger --version 1.0.2026122900 --set persistence.size=1Gi --wait --timeout 8m >/dev/null 2>&1 || fail "chart 1.0 does not install"; up "$1"; }
new() { local n="$1"; shift; helm upgrade "$n" "$chart" --set persistence.size=1Gi "$@" --wait --timeout 8m >/dev/null; up "$n"; }
old own
want 200 -d 'credentials[UserName]=me&credentials[Password]=My-Pass-2026' $W/Login/CreateLoginCreds
new own
want 401 $W/api/vehicles; want 200 -u me:My-Pass-2026 $W/api/vehicles
stop; helm uninstall own --wait >/dev/null
old open
# a login made and taken away again leaves a settings file that says "no login"
want 200 -d 'credentials[UserName]=me&credentials[Password]=My-Pass-2026' $W/Login/CreateLoginCreds; sleep 2
want 200 -u me:My-Pass-2026 -d 'credentials[UserName]=me&credentials[Password]=My-Pass-2026' $W/Login/DestroyLoginCreds; sleep 2
want 200 $W/api/vehicles
new open; want 200 $W/api/vehicles
new open --set auth.password=Closed-Now-2026
want 401 $W/api/vehicles; want 401 -u me:My-Pass-2026 $W/api/vehicles; want 200 -u admin:Closed-Now-2026 $W/api/vehicles
stop; helm uninstall open --wait >/dev/null
echo "upgrade from chart 1.0: ok"
echo "lubelogger gate passed"
