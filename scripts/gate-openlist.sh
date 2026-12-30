#!/usr/bin/env bash
# OpenList gate, on the current kind cluster. Usage: gate-openlist.sh [chart folder]. Passes when:
#   - the setup call is closed from the first answer on, strangers see nothing, and the generated password works,
#   - files go in and out over WebDAV, and the web app's API lists them,
#   - account, storage and files survive a restart, an upgrade to an address with a path and TLS, and an uninstall with a
#     new install,
#   - a new address in X-Forwarded-For from outside the named proxies does not unlock the sign-in.
set -euo pipefail
chart="${1:-quench/openlist}"; n=rtest-openlist; W=http://localhost:18082; tmp="$(mktemp -d)"; pf=""; tls=(); round=0
fail() { echo "::error::$*"; kubectl get pods -o wide; kubectl logs "deployment/$n" --tail 40 || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
admin_pw() { kubectl get secret "$n" -o jsonpath='{.data.admin-password}' | base64 -d; }
call() { curl -s "${tls[@]}" -o "$tmp/r" -w '%{http_code}' "$@" || true; }
want() { local w="$1" c; shift; c="$(call "$@")"; [[ " $w " == *" $c "* ]] || fail "$c instead of $w for ${*: -1}: $(head -c 300 "$tmp/r")"; }
# api <path> <json> [curl flags]: prints the "code" of the answer; OpenList sends HTTP 200 for most errors
api() { local p="$1" b="$2"; shift 2; call -H 'Content-Type: application/json' -d "$b" "$@" "$W$p" >/dev/null; jq -r '.code // "none"' "$tmp/r" 2>/dev/null || echo none; }
login() { api /api/auth/login "$(jq -nc --arg p "$1" '{username:"admin",password:$p}')"; }
check() { # check <when>: one more file, and every earlier one is still there
  round=$((round + 1)); stop; kubectl rollout status "deployment/$n" --timeout=300s >/dev/null
  kubectl port-forward "svc/$n" 18082:5244 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors "$W/ping" 2>/dev/null || fail "no answer ($1)"
  c="$(api /api/public/init/setup '{"username":"thief","password":"thief-1234"}')"; [ "$c" != 200 ] || fail "the setup is open ($1)"
  [ "$(login wrong-password)" = 401 ] || fail "a wrong password: $(head -c 300 "$tmp/r")"
  [ "$(login "$(admin_pw)")" = 200 ] || fail "the admin cannot sign in ($1): $(head -c 300 "$tmp/r")"
  token="$(jq -r .data.token "$tmp/r")"
  if [ "$round" = 1 ]; then
    [ "$(api /api/admin/storage/create '{"mount_path":"/disk","driver":"Local","order":0,"addition":"{\"root_folder_path\":\"/files\",\"thumbnail\":true,\"mkdir_perm\":\"755\"}"}' -H "Authorization: $token")" = 200 ] || fail "add the volume: $(head -c 300 "$tmp/r")"
    # writing over WebDAV is a right to switch on, also for the admin
    call -H "Authorization: $token" "$W/api/admin/user/list" >/dev/null
    me="$(jq -c '.data.content[] | select(.username == "admin") | .permission |= (if (. / 512 | floor) % 2 == 1 then . else . + 512 end)' "$tmp/r")"
    [ "$(api /api/admin/user/update "$me" -H "Authorization: $token")" = 200 ] || fail "the WebDAV right: $(head -c 300 "$tmp/r")"
  fi
  dav=(-u "admin:$(admin_pw)")
  for _ in $(seq 20); do [ "$(call "${dav[@]}" -X PROPFIND "$W/dav/disk")" = 207 ] && break; sleep 1; done
  want "201 204" "${dav[@]}" -T - "$W/dav/disk/file-$round.txt" <<<"written in round $round"
  want 401 "$W/dav/disk/file-1.txt"
  for i in $(seq "$round"); do want 200 "${dav[@]}" "$W/dav/disk/file-$i.txt"; [ "$(cat "$tmp/r")" = "written in round $i" ] || fail "file-$i.txt has other text ($1)"; done
  [ "$(api /api/fs/list '{"path":"/disk"}' -H "Authorization: $token")" = 200 ] || fail "list the folder ($1): $(head -c 300 "$tmp/r")"
  [ "$(jq '[.data.content[].name | select(startswith("file-"))] | length' "$tmp/r")" = "$round" ] || fail "the list ($1): $(head -c 600 "$tmp/r")"
  [ "$(api /api/fs/list '{"path":"/disk"}')" != 200 ] || fail "a stranger lists the folder ($1)"
  echo "$1: $round files"
}
install() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null || fail "install"; }

install
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(admin_pw)"; [ "${#pw}" -ge 24 ] || fail "no generated password"
check "first start"
if kubectl logs "deployment/$n" | grep -F "$pw" >/dev/null; then fail "the admin password is in the log"; fi
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
check "restart"
W="https://$n:18082/files"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set appURL="$W" --set 'trustedProxies={192.0.2.1}' --wait --timeout 8m >/dev/null || fail "upgrade"
kubectl get secret "$n-tls" -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"; tls=(--cacert "$tmp/ca.crt" --resolve "$n:18082:127.0.0.1")
[ "$(admin_pw)" = "$pw" ] || fail "the upgrade made another password"
check "address with a path and TLS"
if curl -fsS -o /dev/null http://localhost:18082/ping 2>/dev/null; then fail "plain HTTP still answers with tls.enabled"; fi
for i in $(seq 7); do c="$(api /api/auth/login '{"username":"admin","password":"guess"}' -H "X-Forwarded-For: 203.0.113.$i")"; done
[ "$c" = 429 ] || fail "seven wrong passwords with new addresses in X-Forwarded-For: $c instead of 429"
echo "sign-in lock: ok"
stop; helm uninstall rtest --wait >/dev/null
W=http://localhost:18082; tls=()
install
[ "$(admin_pw)" = "$pw" ] || fail "the new install made another password"
check "uninstall and new install"
echo "openlist gate passed"
