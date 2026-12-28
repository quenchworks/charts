#!/usr/bin/env bash
# password-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can sign up or sign in with a password at Vaultwarden itself,
#   - the first person signs in with the generated password, has to choose a new one, sets a master password and stores an entry,
#   - a wrong password is refused, and a second person does not see the entry,
#   - people and the entry survive a restart and an upgrade,
#   - an account that is switched off in Keycloak loses its open session in Vaultwarden.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/password-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-vaultwarden --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=vault.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:vault.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls passwords-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic password-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name vault.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in vault.example.com/alive login.example.com/realms/passwords/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [entry]: signs in to Vaultwarden through Keycloak as the Bitwarden web vault
does, sets a master password if there is none, and prints how many entries the person has. With an entry, stores one. Leaves
the refresh token in <ca>.<email>."""
import base64, hashlib, html, http.cookiejar, json, os, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u, uuid
ca, email, pw, new = sys.argv[1:5]; entry = len(sys.argv) > 5
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
V = "https://vault.example.com"
def get(url, data=None, **h):
    try: return web.open(u.Request(url, data, {"Bitwarden-Client-Version": "2026.12.0", **h}), timeout=60)
    except urllib.error.HTTPError as e: return e
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
b64 = lambda b: base64.urlsafe_b64encode(b).decode().rstrip("=")
verifier = b64(os.urandom(48)); back = V + "/sso-connector.html"
r = get(V + "/identity/connect/authorize?" + p.urlencode({"client_id": "web", "redirect_uri": back, "response_type": "code", "scope": "api offline_access",
    "state": b64(os.urandom(24)), "code_challenge": b64(hashlib.sha256(verifier.encode()).digest()), "code_challenge_method": "S256"}))
page = r.read().decode()
if "login.example.com" not in r.geturl(): sys.exit(f"Vaultwarden did not send the person to Keycloak: {r.status} {r.geturl()} {page[:400]}")
r = form(page, username=email, password=pw); page = r.read().decode()
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r = form(page, **{"password-new": new, "password-confirm": new}); page = r.read().decode()
if not r.geturl().startswith(V): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
code = p.parse_qs(p.urlparse(r.geturl()).query).get("code") or sys.exit(f"no code: {r.status} {r.geturl()} {page[:300]}")
r = get(V + "/identity/connect/token", p.urlencode({"grant_type": "authorization_code", "code": code[0], "code_verifier": verifier, "redirect_uri": back, "client_id": "web",
    "scope": "api offline_access", "deviceType": 9, "deviceIdentifier": str(uuid.uuid4()), "deviceName": "gate"}).encode())
t = json.loads(r.read())
if r.status != 200: sys.exit(f"Vaultwarden refused the sign-in: {r.status} {t}")
open(f"{ca}.{email}", "w").write(t["refresh_token"])
def api(path, data=None):
    r = get(V + "/api/" + path, json.dumps(data).encode() if data else None, Authorization="Bearer " + t["access_token"], **{"Content-Type": "application/json"})
    b = r.read().decode(); return r.status, json.loads(b) if b[:1] in ("{", "[") else b[:300]
print("signed in", email)
# not real ciphertext: Vaultwarden cannot read it either way
enc = "2.c21va2VpdjEyMzQ1Njc4OQ==|c21va2VjdA==|c21va2VtYWNtYWNtYWNtYWNtYWNtYWNtYWNtYWM="
if not t.get("Key"):
    key = hashlib.pbkdf2_hmac("sha256", b"gate-master-pass-2026", email.encode(), 600000)
    s, d = api("accounts/set-password", {"masterPasswordHash": base64.b64encode(hashlib.pbkdf2_hmac("sha256", key, b"gate-master-pass-2026", 1)).decode(), "key": enc,
        "kdf": 0, "kdfIterations": 600000, "keys": {"publicKey": base64.b64encode(b"gate").decode(), "encryptedPrivateKey": enc}, "orgIdentifier": api("organizations/domain/sso/verified", {"email": email})[1]["data"][0]["organizationIdentifier"]})
    print("master password set" if s == 200 else f"master password: {s} {d}")
if entry:
    s, d = api("ciphers", {"type": 2, "name": enc, "secureNote": {"type": 0}, "favorite": False})
    print("entry stored" if s == 200 else f"entry: {s} {d}")
s, d = api("sync"); print("entries:", len(d["ciphers"]) if s == 200 else (s, d))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

vault() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Bitwarden-Client-Version: 2026.12.0' "https://vault.example.com/$1" "${@:2}"; }
session() { vault identity/connect/token -d grant_type=refresh_token -d client_id=web --data-urlencode "refresh_token=$(cat "$tmp/ca.crt.$1")"; }

[ "$(vault identity/accounts/register/send-verification-email -H 'Content-Type: application/json' -d '{"email":"stranger@example.com","name":"X"}')" = 400 ] || fail "a stranger can sign up: $(cat "$tmp/r")"
[ "$(vault identity/connect/token -d grant_type=password -d username=first@example.com -d password=x -d scope='api offline_access' -d client_id=web -d deviceType=9 -d deviceIdentifier=3b0a5b5e-0000-4000-8000-000000000001 -d deviceName=gate)" = 400 ] || fail "a password sign-in is not refused"
case "$(cat "$tmp/r")" in *"SSO sign-in is required"*) ;; *) fail "refused for another reason: $(cat "$tmp/r")" ;; esac
echo "only Keycloak signs people in: ok"

first="$(kubectl get secret password-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com\nmaster password set\nentry stored\nentries: 1')" first@example.com "$first" New-Passwords-2026 entry

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/passwords
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Office","credentials":[{"type":"password","value":"Sam-Passwords-2026","temporary":false}]}'
sees "$(printf 'signed in sam@example.com\nmaster password set\nentries: 0')" sam@example.com Sam-Passwords-2026 -
echo "sign-in and vaults: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
for d in vaultwarden keycloak; do kubectl rollout status deployment/$r-$d --timeout=900s >/dev/null; done
answers
sees "entries: 1" first@example.com New-Passwords-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set-string vaultwarden.settings.INVITATIONS_ALLOWED=false --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-vaultwarden --timeout=900s >/dev/null
answers
sees "entries: 1" first@example.com New-Passwords-2026 -
[ "$(kubectl get secret password-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# somebody leaves: the open session ends, not only the next sign-in
sees "entries: 0" sam@example.com Sam-Passwords-2026 -
[ "$(session sam@example.com)" = 200 ] || fail "an open session does not renew: $(cat "$tmp/r")"
jq -r .refresh_token "$tmp/r" > "$tmp/ca.crt.sam@example.com"
echo "  the session lasts $(jq .expires_in "$tmp/r") seconds between two checks"
token
id="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
kc -X PUT "$realm/users/$id" -d "$(kc "$realm/users/$id" | jq -c '.enabled=false')"
code="$(session sam@example.com)"; echo "  switched off: $code $(cut -c1-160 "$tmp/r")"
case "$code" in 400|401) ;; *) fail "a switched-off account keeps its session" ;; esac
sees "refused" sam@example.com Sam-Passwords-2026 -
echo "password-stack gate passed"
