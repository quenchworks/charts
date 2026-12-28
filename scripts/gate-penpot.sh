#!/usr/bin/env bash
# penpot gate, on the current kind cluster. More arguments go to every helm command (a local run can name its own image).
# Passes when, all through the web address:
#   - the app, its settings and its security headers are served, and nothing but /tmp and the volume is writable,
#   - a person registers and signs in, a wrong password is refused, and without a session nothing is shown,
#   - a design file is created, an image is uploaded into it and comes back byte for byte,
#   - file, image and session are still there after a restart and an upgrade, and the secret key stays the same,
#   - with registration.enabled=false nobody can register, and the account still signs in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/penpot; more=("$@")
fail() { echo "::error::$1"; kubectl logs deploy/rtest-penpot -c backend --tail 25 | cut -c1-300 || true; kubectl logs deploy/rtest-penpot -c frontend --tail 10 | cut -c1-300 || true; exit 1; }
tmp="$(mktemp -d)"; B=http://localhost:19001; pf=""
trap 'kill $pf 2>/dev/null || true' EXIT
helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set publicURL=$B "${more[@]}")
open_port() { kill $pf 2>/dev/null || true; kubectl port-forward svc/rtest-penpot 19001:8080 >/dev/null 2>&1 & pf=$!; for _ in $(seq 30); do curl -fsS -o /dev/null "$B/readyz" 2>/dev/null && return 0; sleep 1; done; fail "the backend is not ready behind the web address"; }
# rpc <method> <json> [curl arguments]: the answer in $tmp/a, the status on stdout
rpc() { local m="$1" d="$2"; shift 2; curl -sS -o "$tmp/a" -w '%{http_code}' -H 'Content-Type: application/json' -H 'Accept: application/json' -d "$d" "$@" "$B/api/main/methods/$m"; }
ok() { local s; s="$(rpc "$@")"; [ "$s" = 200 ] || fail "$1 answered $s: $(head -c 300 "$tmp/a")"; }

helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
open_port
page="$(curl -fsS "$B/")"; case "$page" in *"<html"*) ;; *) fail "the app is not served" ;; esac
curl -fsS "$B/js/config.js" | grep "penpotPublicURI = \"$B\"" >/dev/null || fail "config.js lacks the public address"
curl -fsS -D - -o /dev/null "$B/" | grep -i '^x-frame-options: sameorigin' >/dev/null || fail "the security headers are missing"
for c in backend frontend; do if kubectl exec deploy/rtest-penpot -c $c -- touch /usr/x 2>/dev/null; then fail "$c can write to its root filesystem"; fi; done
[ "$(kubectl exec deploy/rtest-penpot -c backend -- sh -c 'env | grep -c "^PENPOT_PORT\|^RTEST_"' || true)" = 0 ] || fail "Service variables reach Penpot"

mail=gate@example.com pass='Gate-Penpot-2026!'
ok prepare-register-profile "{\"fullname\":\"Gate\",\"email\":\"$mail\",\"password\":\"$pass\"}"
ok register-profile "{\"token\":$(jq .token "$tmp/a")}"
login() { rpc login-with-password "{\"email\":\"$mail\",\"password\":\"$1\"}" -c "$tmp/jar"; }
s="$(login wrong-password-1)"; [ "$s" -ge 400 ] || fail "a wrong password answered $s"
[ "$(login "$pass")" = 200 ] || fail "login failed: $(head -c 300 "$tmp/a")"
ok get-profile '{}' -b "$tmp/jar"; [ "$(jq -r .email "$tmp/a")" = $mail ] || fail "not signed in: $(head -c 200 "$tmp/a")"
project="$(jq -r '.defaultProjectId // ."default-project-id"' "$tmp/a")"
ok create-file "{\"project-id\":\"$project\",\"name\":\"Gate file\"}" -b "$tmp/jar"; file="$(jq -r .id "$tmp/a")"
python3 - "$tmp/in.png" <<'P'
import struct, sys, zlib
c = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
raw = b"".join(b"\0" + b"".join(bytes((x * 4, y * 4, 90)) for x in range(64)) for y in range(64))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0)) + c(b"IDAT", zlib.compress(raw)) + c(b"IEND", b""))
P
s="$(curl -sS -o "$tmp/a" -w '%{http_code}' -b "$tmp/jar" -H 'Accept: application/json' -F "file-id=$file" -F is-local=true -F name=gate.png -F "content=@$tmp/in.png;type=image/png" "$B/api/main/methods/upload-file-media-object")"
[ "$s" = 200 ] || fail "the upload answered $s: $(head -c 300 "$tmp/a")"
media="$(jq -r '.mediaId // ."media-id"' "$tmp/a")"
check() { # after every restart
  ok get-profile '{}' -b "$tmp/jar"; [ "$(jq -r .email "$tmp/a")" = $mail ] || fail "the session is gone $1"
  ok get-file "{\"id\":\"$file\"}" -b "$tmp/jar"; [ "$(jq -r .name "$tmp/a")" = "Gate file" ] || fail "the file is gone $1"
  curl -fsS -b "$tmp/jar" -o "$tmp/out.png" "$B/assets/by-id/$media" || fail "the image is not served $1"
  cmp -s "$tmp/in.png" "$tmp/out.png" || fail "the image came back changed $1"
}
check "after the upload"
s="$(rpc get-file "{\"id\":\"$file\"}")"; [ "$s" -ge 400 ] || fail "the file is shown without a session ($s)"
echo "register, sign in, file, upload: ok"

key="$(kubectl get secret rtest-penpot -o jsonpath='{.data.secret-key}')"
kubectl rollout restart deployment/rtest-penpot >/dev/null; kubectl rollout status deployment/rtest-penpot --timeout=600s >/dev/null
open_port; check "after a restart"
helm upgrade rtest "$chart" "${flags[@]}" --set registration.enabled=false --wait --timeout 15m >/dev/null
kubectl rollout status deployment/rtest-penpot --timeout=600s >/dev/null
[ "$(kubectl get secret rtest-penpot -o jsonpath='{.data.secret-key}')" = "$key" ] || fail "the secret key changed on upgrade"
open_port; check "after an upgrade"
s="$(rpc prepare-register-profile '{"fullname":"No","email":"no@example.com","password":"No-Penpot-2026!"}')"; [ "$s" -ge 400 ] || fail "a person can register although registration is off"
[ "$(login "$pass")" = 200 ] || fail "the account cannot sign in after registration was closed"
kubectl get pod -l app.kubernetes.io/name=penpot -o jsonpath='{range .items[*].status.containerStatuses[*]}{.name} restarts {.restartCount}{"\n"}{end}'
echo "penpot gate passed"
