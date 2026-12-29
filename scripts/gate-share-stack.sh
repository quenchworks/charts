#!/usr/bin/env bash
# share-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can take the first setup page, sign up or upload without a sign-in,
#   - the first person signs in with the generated password and has to choose a new one,
#   - the account "admin" signs in with its password from the Secret and can make that person an admin,
#   - a second person uploads a file, by session and by API token, and everybody with the link can open it,
#   - people, sessions, tokens and files survive a restart and an upgrade,
#   - a disabled person cannot sign in, and once deleted in Zipline uploads nothing more.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/share-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-zipline --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=share.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:share.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls share-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic share-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name share.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in share.example.com/api/healthcheck login.example.com/realms/share/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to Zipline through Keycloak as a browser does, prints who
Zipline says it is, and leaves the session cookie in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.CookieJar()
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://share.example.com"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/api/auth/oauth/oidc")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
r, me = get(W + "/api/user")
if r.status != 200: sys.exit(f"refused by Zipline: {r.status} {me[:200]}")
me = json.loads(me)["user"]
print("signed in", me["username"], me["role"])
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if c.domain.startswith("share.")))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
w=https://share.example.com
refused() { local what="$1" code; shift; code="$(own "$@")"; [ "$code" -ge 400 ] || fail "$what: $code $(cut -c1-300 "$tmp/r")"; }
refused "a stranger takes the first setup" -d '{"username":"stranger","password":"Stranger-2026"}' $w/api/setup
refused "a stranger signs up" -d '{"username":"stranger","password":"Stranger-2026"}' $w/api/auth/register
refused "an account without a sign-in" $w/api/user
echo "file of Sam" > "$tmp/sam.txt"
up() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@" -F "file=@$tmp/sam.txt" $w/api/upload; }
code="$(up)"; [ "$code" -ge 400 ] || fail "an upload without a sign-in: $code"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/share
as() { local c="$1"; shift; own -H "Cookie: $(cat "$c")" "$@"; }
first="$(kubectl get secret share-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","enabled":true,"firstName":"Sam","lastName":"Keeper","credentials":[{"type":"password","value":"Sam-Files-2026","temporary":false}]}'
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com USER')" first@example.com "$first" New-Files-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam USER" sam Sam-Files-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
echo "sign-in: ok"

does() { local want="$1" who="$2" code; shift 2; code="$(as "$tmp/$who.token" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
code="$(own -c "$tmp/jar" -d "$(kubectl get secret $r-zipline -o jsonpath='{.data.password}' | base64 -d | jq -Rc '{username:"admin",password:.}')" $w/api/auth/login)"; [ "$code" = 200 ] || fail "the account admin: $code $(cut -c1-300 "$tmp/r")"
awk '$6=="zipline_session"{print $6"="$7}' "$tmp/jar" > "$tmp/admin.token"
does 200 first $w/api/user; me="$(jq -r .user.id "$tmp/r")"
code="$(as "$tmp/first.token" $w/api/users)"; [ "$code" -ge 400 ] || fail "somebody who is no admin lists the people: $code"
does 200 admin -X PATCH -d '{"role":"ADMIN"}' $w/api/users/$me
does 200 first $w/api/users
echo "the first person is an admin: ok"

does 200 sam $w/api/user; id="$(jq -r .user.id "$tmp/r")"
does 200 sam $w/api/user/token; key="$(jq -r .token "$tmp/r")"
code="$(up -H "Cookie: $(cat "$tmp/sam.token")")"; [ "$code" = 200 ] || fail "the upload: $code $(cut -c1-300 "$tmp/r")"
code="$(up -H "Authorization: $key")"; [ "$code" = 200 ] || fail "the upload with a token: $code $(cut -c1-300 "$tmp/r")"
link="$(jq -r '.files[0].url' "$tmp/r")"; echo "  $link"
case "$link" in $w/*) ;; *) fail "the link leads somewhere else" ;; esac
opens() { local code; code="$(own "${link/\/u\//\/raw\/}")"; [ "$code" = 200 ] && cmp -s "$tmp/r" "$tmp/sam.txt" || fail "the link: $code $(cut -c1-200 "$tmp/r")"; }
opens
echo "a file and its link: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-zipline --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
does 200 sam $w/api/user; opens   # with the session from before the restart
sees "signed in first@example.com ADMIN" first@example.com New-Files-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set zipline.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "signed in first@example.com ADMIN" first@example.com New-Files-2026 -
does 200 sam $w/api/user; opens
[ "$(kubectl get secret share-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# somebody who leaves: off in Keycloak, then deleted in Zipline
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Sam-Files-2026 -
code="$(up -H "Authorization: $key")"; [ "$code" = 200 ] || fail "the token ends with the Keycloak account: change the README ($code)"
does 200 first -X DELETE -d '{"delete":false}' $w/api/users/$id
code="$(up -H "Authorization: $key")"; [ "$code" -ge 400 ] || fail "Sam still uploads with the token"
code="$(as "$tmp/sam.token" $w/api/user)"; [ "$code" -ge 400 ] || fail "Sam still has a session"
echo "Sam after the removal: $code, the file: $(own "${link/\/u\//\/raw\/}")"
echo "somebody who leaves: ok"
echo "share-stack gate passed"
