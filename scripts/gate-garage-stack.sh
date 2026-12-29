#!/usr/bin/env bash
# garage-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything or makes an account without Keycloak,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin of LubeLogger,
#   - a second person makes an account, adds a vehicle with a service record, and cannot manage LubeLogger,
#   - a third person does not see that vehicle, and nobody can change their own address to become somebody else,
#   - people and vehicles survive a restart and an upgrade,
#   - LubeLogger starts, and the admin gets in with the password from the Secret, while Keycloak is away,
#   - a person who is switched off in Keycloak cannot sign in, and is out at once when LubeLogger deletes the account.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/garage-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-lubelogger --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=garage.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:garage.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls lubelogger-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
# the webhook of the controller answers a moment after its Pod is ready
n=0; until kubectl create ingress probe --rule='probe.example.com/*=probe:80' --dry-run=server >/dev/null 2>&1; do n=$((n+1)); [ $n -lt 40 ] || { echo "::error::the Ingress webhook does not answer"; exit 1; }; sleep 2; done
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in garage.example.com/health login.example.com/realms/garage/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <who> <username> <password> <new password or ->: signs in to LubeLogger through Keycloak as a browser does,
prints who LubeLogger says it is, and leaves the cookies in <who>.jar beside this file, for curl."""
import html, http.cookiejar, json, os, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, who, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.MozillaCookieJar(os.path.join(os.path.dirname(sys.argv[0]), who + ".jar"))
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://garage.example.com/"
def get(url, data=None):
    try: r = web.open(u.Request(url, data and p.urlencode(data).encode()), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page, re.I)
    return get(html.unescape(m[1]), fields) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, link = get(W + "Login/GetRemoteLoginLink?redirectURLBase64=")
r, page = get(json.loads(link).replace(" ", "%20"))
if not r.geturl().startswith("https://login."): sys.exit(f"no way to Keycloak: {r.status} {r.geturl()} {page[:200]}")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if r.geturl().startswith("https://login."): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip() + r.geturl()[:200])
token = re.search(r'id="inputToken"[^>]*value="([^"]+)"', page)
if token:   # the page that asks for a name
    mail = re.search(r"userEmail = decodeHTMLEntities\('([^']+)'\)", page)
    r, a = get(W + "Login/RegisterOpenIdUser", dict(userName=who, token=token[1], emailAddress=html.unescape(mail[1])))
    print("new account" if json.loads(a)["success"] else "no account: " + a)
r, me = get(W + "api/whoami")
if r.status != 200: sys.exit(f"refused by LubeLogger: {r.status} {me[:200]}")
me = json.loads(me); jar.save(ignore_discard=True, ignore_expires=True)
print("signed in", me["username"], me["emailAddress"] or "-", "admin" if me["isRoot"] == "True" else "user" if me["isAdmin"] == "False" else "?")
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
w=https://garage.example.com; api=$w/api
# does <status> <who> <curl arguments>: a call with the session of that person, as the page makes it
does() { local want="$1" who="$2" code; shift 2; code="$(own -b "$tmp/$who.jar" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
json=(-H 'Content-Type: application/json')
vehicles() { does 200 "$1" $api/vehicles; jq -r '[.[].make] | join(",")' "$tmp/r"; }

for u in vehicles whoami version; do code="$(own $api/$u)"; [ "$code" = 401 ] || fail "a stranger reads $u: $code"; done
own -d 'UserName=stranger&Password=A-Stranger-2026&EmailAddress=stranger@example.com&Token=' $w/Login/Register >/dev/null; jq -e '.success == false' "$tmp/r" >/dev/null || fail "a stranger makes an account: $(cat "$tmp/r")"
own -d 'userName=stranger&emailAddress=stranger@example.com&token=' $w/Login/RegisterOpenIdUser >/dev/null; jq -e '.success == false' "$tmp/r" >/dev/null || fail "a stranger makes an account: $(cat "$tmp/r")"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/garage
first="$(kubectl get secret garage-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
people() { kc $realm/users -d "{\"username\":\"$1\",\"email\":\"$1@example.com\",\"emailVerified\":true,\"enabled\":true,\"firstName\":\"$1\",\"lastName\":\"Driver\",\"credentials\":[{\"type\":\"password\",\"value\":\"Cars-Drive-2026\",\"temporary\":false}]}"; kc "$realm/users?username=$1&exact=true" | jq -r '.[0].id'; }
sam="$(people sam)"; people ali >/dev/null
sees "$(printf 'new account\nsigned in sam sam@example.com user')" sam sam Cars-Drive-2026 -
sees "refused" first first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com first@example.com admin')" first first@example.com "$first" New-Garage-2026
echo "sign-in: ok"

does 200 sam "${json[@]}" -d '{"Year":"2019","Make":"Quenchmobile","Model":"Gate","Identifier":"LicensePlate","LicensePlate":"QW-GATE","FuelType":"Gasoline"}' $api/vehicles/add
[ "$(vehicles sam)" = Quenchmobile ] || fail "no vehicle: $(cat "$tmp/r")"; car="$(jq -r '.[0].id' "$tmp/r")"
does 200 sam "${json[@]}" -d '{"date":"2026-12-01","odometer":"42000","description":"Oil change","cost":"55.50"}' "$api/vehicle/servicerecords/add?vehicleId=$car"
record() { does 200 "$1" "$api/vehicle/servicerecords?vehicleId=$car"; jq -r '.[0].description' "$tmp/r"; }
[ "$(record sam)" = "Oil change" ] || fail "no service record: $(cat "$tmp/r")"
does 302 sam $w/Admin
does 200 first $w/Admin
sees "$(printf 'new account\nsigned in ali ali@example.com user')" ali ali Cars-Drive-2026 -
[ -z "$(vehicles ali)" ] || fail "Ali sees the vehicle of Sam: $(cat "$tmp/r")"
code="$(own -b "$tmp/ali.jar" "$api/vehicle/servicerecords?vehicleId=$car")"; ! grep "Oil change" "$tmp/r" >/dev/null || fail "Ali reads the records of Sam: $code"
echo "a second and a third person: ok"

# Ali on the account page of Keycloak: a new first name is fine, a new address is not
console="$(kc "$realm/clients?clientId=account-console" | jq -c '.[0]')"
kc -X PUT "$realm/clients/$(jq -r .id <<<"$console")" -d "$(jq -c '.directAccessGrantsEnabled = true' <<<"$console")"
me="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=account-console -d grant_type=password -d scope=openid -d username=ali -d password=Cars-Drive-2026 https://login.example.com/realms/garage/protocol/openid-connect/token | jq -r .access_token)"
account() { own -H "Authorization: Bearer $me" -H 'Accept: application/json' "${json[@]}" "$@" https://login.example.com/realms/garage/account/; }
code="$(account)"; [ "$code" = 200 ] || fail "no account page: $code"; mine="$(cat "$tmp/r")"
code="$(account -d "$(jq -c '.firstName = "Alia"' <<<"$mine")")"; [ "$code" = 204 ] || fail "Ali cannot change the first name: $code $(cat "$tmp/r")"
code="$(account -d "$(jq -c '.email = "somebody@example.com"' <<<"$mine")")"; echo "  a new address: $code $(cut -c1-120 "$tmp/r")"
[ "$(kc "$realm/users?username=ali&exact=true" | jq -r '.[0].email')" = ali@example.com ] || fail "Ali changed the address"
echo "nobody becomes somebody else: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-lubelogger --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
[ "$(vehicles sam)" = Quenchmobile ] || fail "the session or the vehicle is gone after a restart"
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set lubelogger.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
[ "$(kubectl get secret garage-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
sees "signed in first@example.com first@example.com admin" first first@example.com New-Garage-2026 -
sees "signed in sam sam@example.com user" sam sam Cars-Drive-2026 -
[ "$(record sam)" = "Oil change" ] || fail "the record is gone after the upgrade"
echo "upgrade: ok"

# Keycloak is away: LubeLogger starts all the same, and the password from its Secret works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-lubelogger >/dev/null; kubectl rollout status deployment/$r-lubelogger --timeout=900s >/dev/null || fail "LubeLogger does not start without Keycloak"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $w/health 2>/dev/null || fail "no answer without Keycloak"
pw="$(kubectl get secret $r-lubelogger -o jsonpath='{.data.password}' | base64 -d)"
code="$(own -u admin:wrong-password $api/whoami)"; [ "$code" = 401 ] || fail "a wrong password: $code"
code="$(own -u "admin:$pw" $api/whoami)"; [ "$code" = 200 ] || fail "the password from the Secret: $code"
[ "$(vehicles sam)" = Quenchmobile ] || fail "an open session does not go on without Keycloak"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then deleted in LubeLogger
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" new sam Cars-Drive-2026 -
[ "$(vehicles sam)" = Quenchmobile ] || fail "the README says that an open session goes on"
does 200 first $w/Admin/GetUserPartialView
id="$(tr -d '\n' < "$tmp/r" | grep -oE 'sam@example\.com.*' | grep -oE 'deleteUser\([0-9]+' | sed -n '1s/[^0-9]//gp')"; [ -n "$id" ] || { cat "$tmp/r"; fail "Sam is not on the admin page"; }
does 200 first -d "userId=$id" $w/Admin/DeleteUser
code="$(own -b "$tmp/sam.jar" $api/vehicles)"; [ "$code" = 401 ] || fail "Sam reads after the account is deleted: $code"
echo "somebody who leaves: ok"
echo "garage-stack gate passed"
