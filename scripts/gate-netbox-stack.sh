#!/usr/bin/env bash
# netbox-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything without a sign-in,
#   - the first person signs in with the generated password, has to choose a new one, and is a superuser who fills the inventory,
#   - a second person sees nothing until a group gives them the right to read, and then changes nothing,
#   - somebody in Keycloak with the name and address of NetBox's own admin does not become that admin,
#   - people, inventory and API tokens survive a restart and an upgrade,
#   - NetBox starts, and "admin" gets in with the password from the Secret, while Keycloak is away,
#   - a disabled person cannot sign in, and once inactive in NetBox reads nothing more.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/netbox-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-netbox --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=netbox.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:netbox.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls netbox-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name netbox.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in netbox.example.com/login/ login.example.com/realms/netbox/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to NetBox through Keycloak as a browser does, prints who
NetBox says it is, and leaves the cookies in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.CookieJar()
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://netbox.example.com"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/login/")
m = re.search(r'<form action="([^"]+)" method="post" class="sso-login-form">(.*?)</form>', page, re.S) or sys.exit("no button for Keycloak")
if "Keycloak" not in m[2]: sys.exit("the button does not say Keycloak")
fields = dict(re.findall(r'name="([^"]+)" value="([^"]*)"', m[2]))
r, page = get(p.urljoin(W, html.unescape(m[1])), p.urlencode(fields).encode(), Referer=W + "/login/", Origin=W)
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
r, me = get(W + "/api/authentication-check/", Accept="application/json")
if r.status != 200: sys.exit(f"refused by NetBox: {r.status} {me[:200]} at {r.geturl()}")
me = json.loads(me); admin = get(W + "/api/users/users/", Accept="application/json")[0].status == 200
print("signed in", me["username"], "admin" if admin else "user")
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if c.domain.startswith("netbox.")))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' -H 'Accept: application/json' "$@"; }
w=https://netbox.example.com
for u in dcim/sites ipam/prefixes users/users; do code="$(own $w/api/$u/)"; [ "$code" = 403 ] || fail "a stranger reads $u: $code"; done
code="$(own -L -w '%{url_effective}' $w/dcim/sites/)"; case "$code" in *"$w/login/"*) ;; *) fail "a stranger sees the sites: $code" ;; esac
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/netbox
first="$(kubectl get secret netbox-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
for v in sam:sam@example.com admin:admin@netbox.invalid; do
  kc $realm/users -d "{\"username\":\"${v%:*}\",\"email\":\"${v#*:}\",\"emailVerified\":true,\"enabled\":true,\"firstName\":\"${v%:*}\",\"lastName\":\"Operator\",\"credentials\":[{\"type\":\"password\",\"value\":\"Rack-Work-2026\",\"temporary\":false}]}"
done
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com admin')" first@example.com "$first" New-Rack-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam user" sam Rack-Work-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
out="$(person admin Rack-Work-2026 - || true)"; echo "  $out"
case "$out" in "signed in admin admin"|"signed in admin user") fail "somebody from Keycloak took over the account admin" ;; "signed in admin"*" user") ;; *) fail "the person named admin: $out" ;; esac
echo "sign-in: ok"

does() { local want="$1" who="$2" code c; shift 2; c="$(cat "$tmp/$who.token")"; code="$(own -H "Cookie: $c" -H "X-CSRFToken: $(sed 's/.*csrftoken=\([^;]*\).*/\1/' <<<"$c")" -H "Referer: $w/" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
does 201 first -d '{"name":"Amman","slug":"amman","status":"active"}' $w/api/dcim/sites/; site="$(jq .id "$tmp/r")"
does 201 first -d "{\"name\":\"Rack 1\",\"site\":$site,\"status\":\"active\",\"u_height\":42}" $w/api/dcim/racks/
does 201 first -d '{"prefix":"10.42.0.0/24","status":"active"}' $w/api/ipam/prefixes/; prefix="$(jq .id "$tmp/r")"
does 201 first -d '{}' $w/api/ipam/prefixes/$prefix/available-ips/; [ "$(jq -r .address "$tmp/r")" = 10.42.0.1/24 ] || fail "the next free address: $(cut -c1-300 "$tmp/r")"
for _ in $(seq 1 30); do does 200 first $w/api/core/background-workers/; [ "$(jq .count "$tmp/r")" = 0 ] || break; sleep 3; done; [ "$(jq .count "$tmp/r")" -ge 1 ] || fail "no worker for background jobs: $(cut -c1-300 "$tmp/r")"
echo "a site, a rack, a prefix and its next free address: ok"

does 403 sam $w/api/dcim/sites/
does 200 first "$w/api/users/users/?username=sam"; samid="$(jq '.results[0].id' "$tmp/r")"
does 201 first -d '{"name":"Readers"}' $w/api/users/groups/; group="$(jq .id "$tmp/r")"
does 201 first -d "{\"name\":\"Read the inventory\",\"enabled\":true,\"object_types\":[\"dcim.site\",\"dcim.rack\",\"ipam.prefix\"],\"actions\":[\"view\"],\"groups\":[$group]}" $w/api/users/permissions/
does 200 first -X PATCH -d "{\"groups\":[$group]}" $w/api/users/users/$samid/
does 200 sam $w/api/dcim/sites/; [ "$(jq -r '.results[0].name' "$tmp/r")" = Amman ] || fail "Sam does not see the site"
does 403 sam -d '{"name":"Aqaba","slug":"aqaba","status":"active"}' $w/api/dcim/sites/
does 403 sam -X DELETE $w/api/dcim/sites/$site/
does 201 first -d "{\"user\":$samid}" $w/api/users/tokens/; key="$(jq -r '"nbt_\(.key).\(.token)"' "$tmp/r")"
reads() { [ "$(own -H "Authorization: Bearer $key" $w/api/dcim/racks/)" = 200 ] && [ "$(jq -r '.results[0].name' "$tmp/r")" = "Rack 1" ] || fail "the token of Sam does not read the rack: $(cut -c1-300 "$tmp/r")"; }
reads
echo "a second person: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-netbox --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
reads
sees "signed in first@example.com admin" first@example.com New-Rack-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set netbox.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
reads
[ "$(kubectl get secret netbox-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
sees "signed in first@example.com admin" first@example.com New-Rack-2026 -
cp "$tmp/person.py.token" "$tmp/first.token"
does 200 first $w/api/users/users/; [ "$(jq .count "$tmp/r")" = 4 ] || fail "not admin, first, sam and the other admin: $(jq -c '[.results[].username]' "$tmp/r")"
echo "upgrade: ok"

# Keycloak is away: NetBox starts all the same, and the password from the Secret of NetBox works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-netbox >/dev/null; kubectl rollout status deployment/$r-netbox --timeout=900s >/dev/null || fail "NetBox does not start without Keycloak"
pw="$(kubectl get secret $r-netbox -o jsonpath='{.data.admin-password}' | base64 -d)"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $w/login/ 2>/dev/null || fail "no answer without Keycloak"
code="$(own -d "{\"username\":\"admin\",\"password\":\"$pw\"}" $w/api/users/tokens/provision/)"; [ "$code" = 201 ] || fail "the password of the Secret: $code"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then inactive in NetBox
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Rack-Work-2026 -
reads   # the README says so: the token lives on
does 200 first -X PATCH -d '{"is_active":false}' $w/api/users/users/$samid/
code="$(own -H "Authorization: Bearer $key" $w/api/dcim/racks/)"; [ "$code" -ge 400 ] || fail "Sam still reads with the token: $code"
does 403 sam $w/api/dcim/sites/
echo "somebody who leaves: ok"
echo "netbox-stack gate passed"
