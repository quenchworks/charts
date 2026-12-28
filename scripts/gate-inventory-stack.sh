#!/usr/bin/env bash
# inventory-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - Homebox comes up by itself although Keycloak starts after it, and takes no passwords and no sign-ups by password,
#   - the first person signs in with the generated password and has to choose a new one,
#   - a wrong password and an address that nobody verified are refused,
#   - a second person sees nothing of the first until invited to the collection, and nothing again once removed,
#   - people, passwords and items survive a restart and an upgrade; an open session stays open; a disabled person cannot sign in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/inventory-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-homebox --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=inventory.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:inventory.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls inventory-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic inventory-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name inventory.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in inventory.example.com/api/v1/status login.example.com/realms/inventory/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [save]: signs in to Homebox through Keycloak as its web page does, and
prints the person and whether the search finds the item of the gate. With save, first makes the item."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; save = sys.argv[5:] == ["save"]
connect = socket.create_connection; jar = http.cookiejar.CookieJar()
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://inventory.example.com"
def get(url, data=None, **k):
    try: r = web.open(u.Request(url, data, **k), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def api(method, path, body=None):
    r, t = get(W + "/api/v1" + path, None if body is None else json.dumps(body).encode(), method=method, headers={"Content-Type": "application/json"})
    if r.status >= 300: sys.exit(f"{method} {path}: {r.status} {t[:300]}")
    return json.loads(t)
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/api/v1/users/login/oidc")
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
if "oidc_error" in r.geturl(): sys.exit("refused by Homebox")
print("signed in", api("GET", "/users/self")["item"]["email"])
if save:
    place = api("GET", "/entities?isLocation=true")["items"][0]
    print("made", api("POST", "/entities", {"name": "Lighthouse lamp", "quantity": 1, "parentId": place["id"]})["id"], "in", place["name"])
print("finds the item" if api("GET", "/entities?q=lighthouse")["items"] else "no item")
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if "inventory" in c.domain))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
own "https://inventory.example.com/api/v1/status" >/dev/null; jq -ce '.oidc | {enabled, autoRedirect, allowLocal}' "$tmp/r" | tee "$tmp/oidc"
[ "$(cat "$tmp/oidc")" = '{"enabled":true,"autoRedirect":true,"allowLocal":false}' ] || fail "the sign-in is not set up"
code="$(own -d '{"name":"Stranger","email":"stranger@example.com","password":"Stranger-2026"}' https://inventory.example.com/api/v1/users/register)"; [ "$code" = 403 ] || fail "a sign-up with a password: $code $(cut -c1-300 "$tmp/r")"
code="$(own -d '{"username":"stranger@example.com","password":"Stranger-2026"}' https://inventory.example.com/api/v1/users/login)"; [ "$code" = 403 ] || fail "a sign-in with a password: $code $(cut -c1-300 "$tmp/r")"
echo "no passwords in Homebox: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/inventory
as() { local c="$1"; shift; own -H "Cookie: $(cat "$c")" "$@"; }
hb=https://inventory.example.com/api/v1
first="$(kubectl get secret inventory-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":false,"enabled":true,"firstName":"Sam","lastName":"Keeper","credentials":[{"type":"password","value":"Sam-Things-2026","temporary":false}]}'
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "refused by Homebox" sam@example.com Sam-Things-2026 -
sees "$(printf 'new password asked\nfirst@example.com\nfinds the item')" first@example.com "$first" New-Things-2026 save
cp "$tmp/person.py.token" "$tmp/first.token"
kc -X PUT "$realm/users/$sam" -d '{"emailVerified":true}'
sees "$(printf 'sam@example.com\nno item')" sam@example.com Sam-Things-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
echo "sign-in and an item: ok"

# the first person shares the collection with Sam
as "$tmp/first.token" $hb/users/self >/dev/null; home="$(jq -r .item.defaultGroupId "$tmp/r")"
shared() { as "$tmp/sam.token" -H "X-Tenant: $home" "$hb/entities?q=lighthouse"; }
code="$(shared)"; [ "$code" = 403 ] || fail "Sam reads the collection without an invitation: $code"
code="$(as "$tmp/first.token" -d '{"uses":1}' $hb/groups/invitations)"; [ "$code" = 201 ] || fail "no invitation: $code $(cut -c1-300 "$tmp/r")"
invite="$(jq -r .token "$tmp/r")"
code="$(as "$tmp/sam.token" -X POST "$hb/groups/invitations/$invite")"; [ "$code" = 200 ] || fail "the invitation is refused: $code $(cut -c1-300 "$tmp/r")"
code="$(shared)"; [ "$code $(jq -r '.items[0].name' "$tmp/r")" = "200 Lighthouse lamp" ] || fail "Sam does not see the shared item: $code $(cut -c1-300 "$tmp/r")"
echo "a shared collection: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-homebox --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
code="$(as "$tmp/first.token" $hb/users/self)"; [ "$code" = 200 ] || fail "the restart signed people out: $code"
sees "$(printf 'first@example.com\nfinds the item')" first@example.com New-Things-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set homebox.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "$(printf 'first@example.com\nfinds the item')" first@example.com New-Things-2026 -
[ "$(kubectl get secret inventory-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# somebody who leaves: off in Keycloak, then out of the shared collection
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam@example.com Sam-Things-2026 -
code="$(shared)"; [ "$code" = 200 ] || fail "Sam's open session ended before the removal: $code"
as "$tmp/sam.token" $hb/users/self >/dev/null; id="$(jq -r .item.id "$tmp/r")"
code="$(as "$tmp/first.token" -X DELETE "$hb/groups/members/$id")"; [ "$code" = 204 ] || fail "removing Sam: $code $(cut -c1-300 "$tmp/r")"
code="$(shared)"; [ "$code" = 403 ] || fail "Sam still reads the collection: $code"
echo "somebody who leaves: ok"
echo "inventory-stack gate passed"
