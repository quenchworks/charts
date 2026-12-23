#!/usr/bin/env bash
# workspace-stack gate, on the current kind cluster. oCIS serves its own address with a certificate from a CA made here,
# and Vikunja trusts that CA, as with a private CA in production. Passes when:
#   - every image is a QuenchWorks build,
#   - a user made in oCIS stores a file there, and signs in to Vikunja with the same account and writes a task,
#   - a wrong password, a made-up code, a sign-up and a Vikunja password login are all refused,
#   - after an upgrade and new pods the file, the task and the sign-in still work.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/workspace-stack
fail() { echo "::error::$1"; exit 1; }
w="$(mktemp -d)"; pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true; rm -r "$w"' EXIT

host=rtest-ocis.default.svc F="https://rtest-ocis.default.svc:9200" T=https://tasks.example.com V=http://127.0.0.1:13456
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=gate CA" -keyout "$w/ca.key" -out "$w/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=$host" -keyout "$w/tls.key" -out "$w/tls.csr" 2>/dev/null
openssl x509 -req -in "$w/tls.csr" -CA "$w/ca.crt" -CAkey "$w/ca.key" -CAcreateserial -days 2 \
  -extfile <(echo "subjectAltName=DNS:$host") -out "$w/tls.crt" 2>/dev/null
kubectl create secret generic gate-tls --from-file="$w/ca.crt" --from-file="$w/tls.crt" --from-file="$w/tls.key" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
cat > "$w/values.yaml" <<V
ocis:
  ocisUrl: $F
  proxyTls: true
  settings: { PROXY_TRANSPORT_TLS_CERT: /gate/tls.crt, PROXY_TRANSPORT_TLS_KEY: /gate/tls.key }
  extraVolumes: [{ name: gate, secret: { secretName: gate-tls } }]
  extraVolumeMounts: [{ name: gate, mountPath: /gate, readOnly: true }]
vikunja:
  extraEnvVars: [{ name: SSL_CERT_FILE, value: /gate/ca.crt }]
  extraVolumes: [{ name: gate, secret: { secretName: gate-tls, items: [{ key: ca.crt, path: ca.crt }] } }]
  extraVolumeMounts: [{ name: gate, mountPath: /gate, readOnly: true }]
V
values=(-f "$chart/ci/default-values.yaml" -f "$w/values.yaml")

if [ -z "${SKIP_INSTALL:-}" ]; then
  helm dependency build "$chart" >/dev/null
  helm install rtest "$chart" "${values[@]}" --wait --timeout 15m >/dev/null
fi
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 2 ] || fail "expected two images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

oc() { curl -sS --cacert "$w/ca.crt" --connect-to "$host:9200:127.0.0.1:19200" "$@"; }
until_ok() { # <seconds> <what> <command...>
  local end=$((SECONDS + $1)) what="$2"; shift 2
  until "$@"; do [ "$SECONDS" -lt "$end" ] || fail "$what"; sleep 4; done
}
forward() {
  [ ${#pfs[@]} = 0 ] || kill "${pfs[@]}" 2>/dev/null || true
  pfs=()
  kubectl port-forward svc/rtest-ocis 19200:9200 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/rtest-vikunja 13456:80 >/dev/null 2>&1 & pfs+=($!)
  ocis_up() { [ "$(oc -o /dev/null -w '%{http_code}' -u "admin:$admin_pw" "$F/graph/v1.0/me" 2>/dev/null)" = 200 ]; }
  offered() { curl -fsS "$V/api/v1/info" 2>/dev/null | jq -e '.auth.openid_connect.providers[]? | select(.key == "ocis")' >/dev/null; }
  until_ok 240 "oCIS does not answer" ocis_up
  until_ok 420 "Vikunja does not offer the login through oCIS: $(kubectl logs rtest-vikunja-0 --tail=5)" offered
}
admin_pw="$(kubectl get secret rtest-ocis -o jsonpath='{.data.admin-password}' | base64 -d)"
user=mona pw='Gate-Workspace-2026!'

# sign_in <password>: the browser's way from oCIS's login form to the code for Vikunja; prints the code
sign_in() {
  local q='client_id=vikunja&response_type=code&scope=openid%20profile%20email&state=gate&redirect_uri='"$(jq -rn --arg u "$T/auth/openid/ocis" '$u|@uri')"
  rm -f "$w/jar"
  oc -c "$w/jar" -o "$w/logon" -H 'Kopano-Konnect-XSRF: 1' -H "Referer: $F/signin/v1/identifier" -H "Origin: $F" -H 'Content-Type: application/json' \
    -d "$(jq -n --arg u "$user" --arg p "$1" --arg r "$T/auth/openid/ocis" '{params:[$u,$p,"1"],state:"gate",hello:{scope:"openid profile email",client_id:"vikunja",redirect_uri:$r,flow:"oidc"}}')" \
    "$F/signin/v1/identifier/_/logon"
  oc -b "$w/jar" -c "$w/jar" -o /dev/null -w '%{redirect_url}' "$F/signin/v1/identifier/_/authorize?$q&prompt=none" | sed -n 's/.*[?&]code=\([^&]*\).*/\1/p'
}
# tasks_token <code>: what Vikunja's page does with the code; prints the token
tasks_token() {
  curl -sS -H 'Content-Type: application/json' -d "$(jq -n --arg c "$1" --arg r "$T/auth/openid/ocis" '{code:$c,scope:"openid profile email",redirect_url:$r}')" \
    "$V/api/v1/auth/openid/ocis/callback" | tee "$w/callback" | jq -r '.token // empty'
}
code() { curl -sS -o /dev/null -w '%{http_code}' "$@"; }
forward

made="$(oc -u "admin:$admin_pw" -H 'Content-Type: application/json' -d "$(jq -n --arg u "$user" --arg p "$pw" \
  '{onPremisesSamAccountName:$u,displayName:"Mona Gate",mail:"mona@example.com",passwordProfile:{password:$p}}')" "$F/graph/v1.0/users")"
[ -n "$(jq -r '.id // empty' <<<"$made")" ] || fail "no user in oCIS: $made"
echo "from mona" > "$w/note.txt"
c="$(oc -o /dev/null -w '%{http_code}' -u "$user:$pw" -T "$w/note.txt" "$F/remote.php/webdav/note.txt")"
[ "$c" = 201 ] || fail "upload to oCIS: $c"

got="$(sign_in "$pw")"; [ -n "$got" ] || fail "oCIS gave no code: $(cat "$w/logon")"
token="$(tasks_token "$got")"; [ -n "$token" ] || fail "Vikunja refused the login: $(cat "$w/callback")"
me="$(curl -fsS -H "Authorization: Bearer $token" "$V/api/v1/user")"
[ "$(jq -r .email <<<"$me")" = mona@example.com ] || fail "not mona: $me"
project="$(curl -fsS -H "Authorization: Bearer $token" "$V/api/v1/projects" | jq -r '.[0].id')"
curl -fsS -X PUT -H "Authorization: Bearer $token" -H 'Content-Type: application/json' -d '{"title":"gate task"}' "$V/api/v1/projects/$project/tasks" >/dev/null
echo "one account in oCIS: a file there, a task in Vikunja"

[ -z "$(sign_in wrong-password)" ] || fail "oCIS signs in with a wrong password"
[ -z "$(tasks_token made-up-code)" ] || fail "Vikunja takes a made-up code"
[ "$(code "$V/api/v1/projects")" = 401 ] || fail "Vikunja shows projects to anyone"
new='{"username":"stranger","password":"Stranger-2026!","email":"stranger@example.com"}'
case "$(code -H 'Content-Type: application/json' -d "$new" "$V/api/v1/register")" in 2*) fail "anyone can sign up in Vikunja" ;; esac
case "$(code -H 'Content-Type: application/json' -d '{"username":"mona","password":"x"}' "$V/api/v1/login")" in 2*) fail "Vikunja has a password login" ;; esac

before="$(kubectl get secret workspace-vikunja -o jsonpath='{.data}')"
helm upgrade rtest "$chart" "${values[@]}" --wait --timeout 15m >/dev/null
[ "$(kubectl get secret workspace-vikunja -o jsonpath='{.data}')" = "$before" ] || fail "the upgrade changed the secrets"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
kubectl rollout status deployment/rtest-ocis --timeout=600s >/dev/null
kubectl rollout status statefulset/rtest-vikunja --timeout=600s >/dev/null
forward
read_note() { [ "$(oc -u "$user:$pw" "$F/remote.php/webdav/note.txt")" = "from mona" ]; }
until_ok 120 "the file is gone" read_note
token="$(tasks_token "$(sign_in "$pw")")"; [ -n "$token" ] || fail "no login after the restart: $(cat "$w/callback")"
[ "$(curl -fsS -H "Authorization: Bearer $token" "$V/api/v1/projects/$project/tasks" | jq -r '.[0].title')" = "gate task" ] || fail "the task is gone"
echo "workspace-stack: one sign-in for files and tasks, strangers refused, all kept over an upgrade and new pods: ok"
