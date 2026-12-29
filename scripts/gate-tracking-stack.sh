#!/usr/bin/env bash
# tracking-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can sign up in Traccar or read anything without a sign-in,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin,
#   - a person whose address is not verified, or with a wrong password, is refused,
#   - a phone sends its position over https, only for a device that Traccar knows,
#   - a second person sees that device only after the admin shares it,
#   - people, positions and tokens survive a restart and an upgrade,
#   - Traccar starts, and the admin signs in with the password from the Secret, while Keycloak is away,
#   - a disabled person cannot sign in, and once deleted in Traccar reads nothing more.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/tracking-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-traccar --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=tracking.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:tracking.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls tracking-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name tracking.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in tracking.example.com/api/server login.example.com/realms/tracking/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to Traccar through Keycloak as a browser does, prints who
Traccar says it is, and leaves the session cookie in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.CookieJar()
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://tracking.example.com"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/api/session/openid/auth")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
r, me = get(W + "/api/session")
if r.status != 200: sys.exit(f"refused by Traccar: {r.status} {me[:200]}")
me = json.loads(me)
print("signed in", me["email"], "admin" if me["administrator"] else "user")
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if c.domain.startswith("tracking.")))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
w=https://tracking.example.com
refused() { local what="$1" code; shift; code="$(own "$@")"; [ "$code" -ge 400 ] || fail "$what: $code $(cut -c1-300 "$tmp/r")"; }
refused "a stranger signs up" -d '{"name":"stranger","email":"stranger@example.com","password":"Stranger-2026"}' $w/api/users
refused "devices without a sign-in" $w/api/devices
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/tracking
first="$(kubectl get secret tracking-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
for v in sam:true kim:false; do
  kc $realm/users -d "{\"username\":\"${v%:*}\",\"email\":\"${v%:*}@example.com\",\"emailVerified\":${v#*:},\"enabled\":true,\"firstName\":\"${v%:*}\",\"lastName\":\"Driver\",\"credentials\":[{\"type\":\"password\",\"value\":\"Fleet-Drive-2026\",\"temporary\":false}]}"
done
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com admin')" first@example.com "$first" New-Fleet-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam@example.com user" sam Fleet-Drive-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
sees "refused" kim Fleet-Drive-2026 -
echo "sign-in: ok"

does() { local want="$1" who="$2" code; shift 2; code="$(own -H "Cookie: $(cat "$tmp/$who.token")" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
does 200 first $w/api/users; [ "$(jq length "$tmp/r")" = 2 ] || fail "not two people: $(cut -c1-500 "$tmp/r")"
samid="$(jq '.[]|select(.email=="sam@example.com").id' "$tmp/r")"
phone() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
code="$(phone "$w/trackers?id=unknown-1&lat=31.95&lon=35.93&timestamp=$(date +%s)")"; [ "$code" = 400 ] || fail "a position of an unknown device: $code"
does 200 first -d '{"name":"Van 1","uniqueId":"van-7f3a91"}' $w/api/devices; dev="$(jq .id "$tmp/r")"
code="$(phone "$w/trackers?id=van-7f3a91&lat=31.90&lon=35.93&speed=10&timestamp=$(($(date +%s) - 60))")"; [ "$code" = 200 ] || fail "the position: $code"
at() { local i; for i in $(seq 1 20); do does 200 first "$w/api/positions?deviceId=$dev"; [ "$(jq -r '.[0].latitude' "$tmp/r")" = "$1" ] && return; sleep 1; done; fail "the van is not at $1: $(cut -c1-300 "$tmp/r")"; }
at 31.9
# the phone app sends JSON
code="$(phone -H 'Content-Type: application/json' -d "{\"device_id\":\"van-7f3a91\",\"location\":{\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%S.000Z)\",\"coords\":{\"latitude\":31.95,\"longitude\":35.93,\"accuracy\":5,\"speed\":5,\"heading\":90,\"altitude\":800},\"is_moving\":true,\"odometer\":10,\"event\":\"motionchange\",\"battery\":{\"level\":0.8,\"is_charging\":false},\"activity\":{\"type\":\"in_vehicle\"}}}" $w/trackers)"; [ "$code" = 200 ] || fail "the position as JSON: $code"
at 31.95
echo "a phone over https: ok"
does 200 sam $w/api/devices; [ "$(jq length "$tmp/r")" = 0 ] || fail "Sam sees a device that nobody shared"
code="$(own -H "Cookie: $(cat "$tmp/sam.token")" $w/api/devices/$dev)"; [ "$code" -ge 400 ] || fail "Sam reads the device by its number: $code"
does 204 first -d "{\"userId\":$samid,\"deviceId\":$dev}" $w/api/permissions
drives() { [ "$(own -H "Authorization: Bearer $key" $w/api/devices)" = 200 ] && [ "$(jq -r '.[0].name' "$tmp/r")" = "Van 1" ] || fail "Sam does not see the van with the token: $(cut -c1-300 "$tmp/r")"; }
code="$(phone -H "Cookie: $(cat "$tmp/sam.token")" -d "expiration=$(date -u -d '+2 days' +%Y-%m-%dT%H:%M:%SZ)" $w/api/session/token)"; [ "$code" = 200 ] || fail "the access token: $code $(cut -c1-300 "$tmp/r")"
key="$(cat "$tmp/r")"
drives
echo "sharing a device: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-traccar --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
drives
sees "signed in first@example.com admin" first@example.com New-Fleet-2026 -
cp "$tmp/person.py.token" "$tmp/first.token"; at 31.95
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set traccar.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
drives
[ "$(kubectl get secret tracking-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# Keycloak is away: Traccar starts all the same, and the password from the Secret of Traccar works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-traccar >/dev/null; kubectl rollout status deployment/$r-traccar --timeout=600s >/dev/null || fail "Traccar does not start without Keycloak"
pw="$(kubectl get secret $r-traccar -o jsonpath='{.data.admin-password}' | base64 -d)"
code="$(curl -s -o "$tmp/r" -w '%{http_code}' --retry 30 --retry-delay 2 --retry-all-errors -f --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 --data-urlencode email=first@example.com --data-urlencode "password=$pw" $w/api/session)" || true
[ "$code" = 200 ] && jq -e .administrator "$tmp/r" >/dev/null || fail "the password of the Secret: $code"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then deleted in Traccar
sees "signed in first@example.com admin" first@example.com New-Fleet-2026 -
cp "$tmp/person.py.token" "$tmp/first.token"
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Fleet-Drive-2026 -
drives   # the README says so: the token lives on
does 204 first -X DELETE $w/api/users/$samid
code="$(own -H "Authorization: Bearer $key" $w/api/devices)"; [ "$code" -ge 400 ] || fail "Sam still reads with the token: $code"
echo "somebody who leaves: ok"
echo "tracking-stack gate passed"
