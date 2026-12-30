#!/usr/bin/env bash
# opencloud gate, on the current kind cluster. Usage: gate-opencloud.sh [chart folder]. Passes when:
#   - the web UI and the sign-in page answer, the generated password opens the admin's files and a wrong one does not,
#   - a file sent over WebDAV comes back the same after a restart, and after a move to an own address with TLS ending
#     at an ingress,
#   - an uninstall keeps the volume and the Secret, and a new install goes on with them.
set -euo pipefail
chart="${1:-quench/opencloud}"; W=https://localhost:19200; tmp="$(mktemp -d)"; pf=""
fail() { echo "::error::$*"; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
up() {
  stop; kubectl rollout status deployment/rtest-opencloud --timeout=600s >/dev/null
  kubectl port-forward svc/rtest-opencloud 19200:9200 >/dev/null 2>&1 & pf=$!
  for _ in $(seq 60); do
    curl -ks -o "$tmp/st" "$W/status.php" && jq -e '.installed == true' "$tmp/st" >/dev/null 2>&1 && return 0; sleep 2
  done
  fail "status.php never says installed"
}
# dav <password> [curl options]: prints the status, body in $tmp/r. The storage services come up after status.php (5xx until then).
dav() {
  local pw="$1" c=000; shift
  for _ in $(seq 60); do
    c="$(curl -ks -o "$tmp/r" -w '%{http_code}' -u "admin:$pw" "$@" "$W/remote.php/webdav/gate.bin")" || true
    case "$c" in 000|50?) sleep 2 ;; *) break ;; esac
  done
  echo "$c"
}
page() { curl -ksf -o "$tmp/page" "$W$1" && grep -q "$2" "$tmp/page" || fail "no $3"; }
kept() { local c; c="$(dav "$pw")"; [ "$c" = 200 ] && cmp -s "$tmp/r" "$tmp/gate.bin" || fail "the file $1: $c"; }
install() { helm "$1" rtest "$chart" -f "$chart/ci/default-values.yaml" "${@:2}" --wait --timeout 15m >/dev/null; up; }

head -c 3000000 /dev/urandom >"$tmp/gate.bin"
install install
[ "$(kubectl get pod -l app.kubernetes.io/name=opencloud -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
want="$(awk -F'"' '/^appVersion:/{print $2}' "$chart/Chart.yaml")"
v="$(kubectl exec deploy/rtest-opencloud -c opencloud -- /usr/bin/opencloud version --skip-services)"
grep -qx "Version: $want" <<<"$v" || fail "version: $v, not $want"
pw="$(kubectl get secret rtest-opencloud -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
page / 'id="opencloud"' "web UI"; page /signin/v1/identifier '<script' "sign-in page"
c="$(dav "$pw" -T "$tmp/gate.bin")"; [ "$c" = 201 ] || fail "upload: $c $(head -c 300 "$tmp/r")"
[ "$(dav wrong-password-1)" = 401 ] || fail "a wrong password was not refused"
[ "$(curl -ks -o /dev/null -w '%{http_code}' "$W/remote.php/webdav/gate.bin")" = 401 ] || fail "a file is open without sign-in"
kept "after the upload"; echo "web UI, sign-in, 3 MB up and down: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; kept "after a restart"; echo "restart: ok"

W=http://localhost:19200; install upgrade --set publicUrl=https://cloud.example.com --set proxyTls=false; kept "behind an ingress"
curl -sf "$W/.well-known/openid-configuration" >"$tmp/oidc"
[ "$(jq -r .issuer "$tmp/oidc")" = https://cloud.example.com ] || fail "the sign-in address: $(head -c 300 "$tmp/oidc")"
head -c 2000000 /dev/urandom >"$tmp/gate.bin"
c="$(dav "$pw" -T "$tmp/gate.bin")"; [[ "$c" == 2* ]] || fail "upload behind an ingress: $c"
kept "after a new version of it"
echo "own address, TLS at the ingress: ok"

stop; helm uninstall rtest --wait >/dev/null
kubectl get pvc/rtest-opencloud secret/rtest-opencloud >/dev/null || fail "the uninstall removed the volume or the Secret"
W=https://localhost:19200; install install; kept "after an uninstall and a new install"
echo "uninstall keeps the data: ok"
