#!/usr/bin/env bash
# forward-auth-stack gate, on the current kind cluster, in front of the catalog's go-httpbin. Passes when:
#   - every image is a QuenchWorks build, and a render without a domain is refused,
#   - without a sign-in the visitor is sent to the sign-in page and gets nothing of the app; plain HTTP goes to HTTPS,
#   - a wrong password fails, the right one opens the app, and the app learns the user,
#   - a Remote-User header that the visitor sends does not reach the app, signed in or not, and Authelia judges the real
#     host, not an X-Forwarded-Host from the visitor,
#   - an app without the annotation stays open, as the README says,
#   - with two_factor the password alone fails and a code opens the app, also after new pods,
#   - without Authelia the app stays closed.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/forward-auth-stack
fail() { echo "::error::$1"; kubectl logs deploy/rtest-authelia --tail=20 || true; kubectl logs deploy/rtest-traefik --tail=10 || true; exit 1; }
w="$(mktemp -d)"; pf=""
trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true; rm -r "$w"' EXIT
pass="gate-$(openssl rand -hex 8)"

helm dependency build "$chart" >/dev/null
if helm template x "$chart" >/dev/null 2>"$w/err"; then fail "a render without a domain went through"; fi
grep -q 'global.auth.domain is required' "$w/err" || fail "no hint about the missing domain: $(cat "$w/err")"

if [ -z "${SKIP_INSTALL:-}" ]; then
  kubectl run hash --restart=Never --image=ghcr.io/quenchworks/images/authelia:4.39.28 \
    --command -- authelia crypto hash generate argon2 --password "$pass" >/dev/null
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/hash --timeout=180s >/dev/null
  hash="$(kubectl logs hash | sed -n 's/^Digest: //p')"; kubectl delete pod hash >/dev/null
  [ -n "$hash" ] || fail "no password hash"
  printf 'users:\n  mona:\n    displayname: Mona\n    email: mona@example.com\n    password: "%s"\n    groups: [family]\n' "$hash" > "$w/users.yml"
  kubectl create secret generic forward-auth-users --from-file=users.yml="$w/users.yml" >/dev/null
  helm install app oci://ghcr.io/quenchworks/charts/go-httpbin --version 1.0.2026121400 --wait --timeout 5m >/dev/null
  helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m >/dev/null
fi
# the README's Ingress, for this app and this namespace, and the same without the sign-in
svc="$(kubectl get svc -l app.kubernetes.io/instance=app -o jsonpath='{.items[0].metadata.name} {.items[0].spec.ports[0].port}')"
sed -n '/^apiVersion: networking/,/^```$/p' "$chart/README.md" | grep -v '^```$' |
  sed "s/auth-forward-auth@/default-forward-auth@/; s/my-app.home.example.com/app.gate.example.com/; s/name: my-app, port: { number: 80 }/name: ${svc% *}, port: { number: ${svc#* } }/" > "$w/ingress.yaml"
grep -q 'default-forward-auth@kubernetescrd' "$w/ingress.yaml" || fail "no protected Ingress in the README"
kubectl apply -f "$w/ingress.yaml" >/dev/null
sed '/router.middlewares/d; s/name: my-app$/name: open-app/; s/app.gate.example.com/open.gate.example.com/' "$w/ingress.yaml" | kubectl apply -f - >/dev/null

imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

A=https://app.gate.example.com S=https://auth.gate.example.com
c() { curl -sk --max-time 20 --connect-to ::127.0.0.1:18443 -H 'Accept: text/html' "$@" || true; }
code() { c -o /dev/null -w '%{http_code}' "$@"; }
forward() { # until the open app answers and Authelia is up
  [ -z "$pf" ] || { kill "$pf" 2>/dev/null; wait "$pf" 2>/dev/null; } || true
  pf=""
  kubectl rollout status deployment/rtest-traefik --timeout=300s >/dev/null
  for _ in $(seq 60); do
    if [ -z "$pf" ] || ! kill -0 "$pf" 2>/dev/null; then
      kubectl port-forward svc/rtest-traefik 18443:443 18080:80 >/dev/null 2>&1 & pf=$!; sleep 2
    fi
    [ "$(code https://open.gate.example.com/get)" = 200 ] && [ "$(code "$S/api/health")" = "${1:-200}" ] && return; sleep 2
  done
  fail "not reachable: open app $(code https://open.gate.example.com/get), sign-in $(code "$S/api/health")"
}
closed() { # the visitor is sent to the sign-in page and gets nothing of the app
  local out; out="$(c -i "$@" "$A/headers")"
  grep -qE '^HTTP/[0-9.]+ 302' <<<"$out" || fail "a visitor who is not signed in got: $(head -1 <<<"$out")"
  grep -qiE "^location: $S/\?rd=https(:|%3A)(/|%2F){2}app\.gate\.example\.com(/|%2F)" <<<"$out" || fail "sent to the wrong place: $(grep -i '^location' <<<"$out")"
  if grep -q '"headers"' <<<"$out"; then fail "the app's answer leaked"; fi
}
login() { # <password>: prints the status, fills the cookie jar
  rm -f "$w/jar"
  code -c "$w/jar" -H 'Content-Type: application/json' -d "{\"username\":\"mona\",\"password\":\"$1\",\"keepMeLoggedIn\":false}" "$S/api/firstfactor"
}
opened() {
  local out; out="$(c -b "$w/jar" -H 'Remote-User: root' "$A/headers")"
  grep -q '"Remote-User"' <<<"$out" || fail "signed in, but the app did not answer or does not know the user: $out"
  grep -A2 '"Remote-User"' <<<"$out" | grep -q mona || fail "the app got another user: $out"
  if grep -A2 '"Remote-User"' <<<"$out" | grep -q root; then fail "the visitor's own Remote-User reached the app: $out"; fi
}

forward; closed; closed -H 'Remote-User: mona'
closed -H 'X-Forwarded-Host: open.gate.example.com' -H 'X-Forwarded-Uri: /other'
loc="$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -H 'Host: app.gate.example.com' http://127.0.0.1:18080/x)"
[ "$loc" = "301 https://app.gate.example.com/x" ] || [ "$loc" = "308 https://app.gate.example.com/x" ] || fail "plain HTTP: $loc"
[ "$(login wrong-password)" = 401 ] || fail "a wrong password was not refused"
closed -b "$w/jar"
[ "$(login "$pass")" = 200 ] || fail "the right password was refused"
opened
echo "password: closed without it, open with it, and the app knows who it is"

upgrade() { helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m "$@" >/dev/null; }
upgrade --set global.auth.policy=two_factor; forward
[ "$(login "$pass")" = 200 ] || fail "two_factor: the password step failed"
closed -b "$w/jar"
kubectl exec deploy/rtest-authelia -- authelia storage user totp generate mona --config /config/configuration.yml > "$w/totp" 2>&1 || fail "no code generator: $(cat "$w/totp")"
secret="$(grep -o 'secret=[A-Z2-7]*' "$w/totp" | head -1 | cut -d= -f2)"; [ -n "$secret" ] || fail "no secret in: $(cat "$w/totp")"
second() {
  local t; t="$(python3 - "$secret" <<'P'
import base64, hashlib, hmac, struct, sys, time
s = sys.argv[1]; k = base64.b32decode(s + "=" * (-len(s) % 8))
h = hmac.new(k, struct.pack(">Q", int(time.time()) // 30), hashlib.sha1).digest(); o = h[-1] & 15
print(f"{(struct.unpack('>I', h[o:o + 4])[0] & 0x7fffffff) % 1000000:06d}")
P
)"
  code -b "$w/jar" -c "$w/jar" -H 'Content-Type: application/json' -d "{\"token\":\"$t\"}" "$S/api/secondfactor/totp"
}
[ "$(second)" = 200 ] || fail "the code was refused"
opened
echo "two_factor: the password alone is not enough, a code opens the app"

kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
kubectl rollout status deployment/rtest-authelia --timeout=300s >/dev/null
forward; closed -b "$w/jar"
[ "$(login "$pass")" = 200 ] || fail "after new pods: the password was refused"
sleep 31   # a code works once
[ "$(second)" = 200 ] || fail "after new pods: the code was refused, so the database is gone"
opened

kubectl scale deployment/rtest-authelia --replicas=0 >/dev/null
kubectl wait --for=delete pod -l app.kubernetes.io/name=authelia --timeout=120s >/dev/null
forward 404   # what Traefik says for a service without pods
# Traefik tries for 30 seconds before it refuses
out="$(c -i --max-time 90 -b "$w/jar" "$A/headers")"
grep -qE '^HTTP/[0-9.]+ 5' <<<"$out" || fail "without Authelia: $(head -1 <<<"$out")"
if grep -q '"headers"' <<<"$out"; then fail "without Authelia the app is open"; fi
echo "forward-auth-stack: closed without a sign-in, one sign-in, a second factor, closed without Authelia: ok"
