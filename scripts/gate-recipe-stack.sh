#!/usr/bin/env bash
# recipe-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can sign up at Mealie, and its page offers Keycloak and no password form,
#   - the first person signs in with the generated password, has to choose a new one, and is an admin,
#   - a wrong password and an address that is not verified are refused, and a second person sees the recipe but is no admin,
#   - people, passwords and recipes survive a restart and an upgrade, and an open session stays open,
#   - the group admin in Keycloak makes an admin at the next sign-in, and takes it away again,
#   - somebody who is deleted in Mealie loses the open session, and a disabled person cannot sign in,
#   - Mealie's own first admin has the generated password and not the known one.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/recipe-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-mealie --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=recipes.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:recipes.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls recipe-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic recipe-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name recipes.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in recipes.example.com/api/app/about login.example.com/realms/recipes/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [cook]: signs in to Mealie through Keycloak as its web page does, and
prints whether the person is an admin and whether the recipe of the gate is there. With cook, first makes the recipe."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; cook = sys.argv[5:] == ["cook"]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://recipes.example.com"; token = ""
def get(url, data=None, **k):
    try: r = web.open(u.Request(url, data, **k), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def api(method, path, body=None):
    r, t = get(W + "/api" + path, None if body is None else json.dumps(body).encode(), method=method, headers={"Content-Type": "application/json", **({"Authorization": "Bearer " + token} if token else {})})
    if r.status >= 300: sys.exit(f"{method} {path}: {r.status} {t[:300]}")
    return json.loads(t)
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
about = api("GET", "/app/about")
if about["allowPasswordLogin"] or about["allowSignup"] or not (about["enableOidc"] and about["oidcRedirect"]): sys.exit(f"the page does not go to Keycloak only: {about}")
r, page = get(W + "/api/auth/oauth")
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W + "/login"): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
token = api("GET", "/auth/oauth/callback?" + p.urlparse(r.geturl()).query)["access_token"]
me = api("GET", "/users/self")
print("signed in", me["email"], "admin" if me["admin"] else "no admin")
if cook: print("made", api("POST", "/recipes", {"name": "Lighthouse soup"}))
print("sees the recipe" if any(x["slug"] == "lighthouse-soup" for x in api("GET", "/recipes")["items"]) else "no recipe")
open(sys.argv[0] + ".token", "w").write(token)
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
code="$(own -d '{"group":"Home","household":"Family","email":"stranger@example.com","username":"stranger","fullName":"Stranger","password":"Stranger-2026","passwordConfirm":"Stranger-2026","advanced":false,"private":false}' https://recipes.example.com/api/users/register)"
[ "$code" = 403 ] || fail "a stranger signs up at Mealie: $code $(cut -c1-300 "$tmp/r")"
builtin() { curl -s -o /dev/null -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d username=changeme@example.com --data-urlencode "password=$1" https://recipes.example.com/api/auth/token; }
code="$(builtin MyPassword) $(builtin "$(kubectl get secret $r-mealie -o jsonpath='{.data.admin-password}' | base64 -d)")"
[ "$code" = "401 200" ] || fail "the admin that Mealie brings along, known and generated password: $code"
echo "nobody signs up, and no known password: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/recipes
first="$(kubectl get secret recipe-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
user() { kc $realm/users -d "{\"username\":\"$1\",\"email\":\"$1@example.com\",\"emailVerified\":$2,\"enabled\":true,\"firstName\":\"$1\",\"lastName\":\"Kitchen\",\"credentials\":[{\"type\":\"password\",\"value\":\"Sam-Soup-2026\",\"temporary\":false}]}"; }
user sam true; user eve false
sees "refused" first@example.com wrong-password -
sees "callback" eve@example.com Sam-Soup-2026 -
sees "$(printf 'new password asked\nfirst@example.com admin\nsees the recipe')" first@example.com "$first" New-Soup-2026 cook
sees "$(printf 'sam@example.com no admin\nsees the recipe')" sam@example.com Sam-Soup-2026 -
echo "sign-in and recipes: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-mealie --timeout=900s >/dev/null; answers; }
session() { own -H "Authorization: Bearer $(cat "$tmp/person.py.token")" https://recipes.example.com/api/users/self; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
code="$(session)"; [ "$code" = 200 ] || fail "the restart signed people out: $code"
sees "$(printf 'first@example.com admin\nsees the recipe')" first@example.com New-Soup-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set mealie.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "$(printf 'first@example.com admin\nsees the recipe')" first@example.com New-Soup-2026 -
[ "$(kubectl get secret recipe-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# the group in Keycloak decides at every sign-in
token
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"; group="$(kc "$realm/groups?search=admin&exact=true" | jq -r '.[0].id')"
kc -X PUT "$realm/users/$sam/groups/$group"; sees "sam@example.com admin" sam@example.com Sam-Soup-2026 -
kc -X DELETE "$realm/users/$sam/groups/$group"; sees "sam@example.com no admin" sam@example.com Sam-Soup-2026 -
echo "the group decides who is an admin: ok"

# somebody who leaves: off in Keycloak, then deleted in Mealie
session >/dev/null; id="$(jq -r .id "$tmp/r")"; cp "$tmp/person.py.token" "$tmp/sam.token"
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam@example.com Sam-Soup-2026 -
sees "first@example.com admin" first@example.com New-Soup-2026 -
code="$(own -X DELETE -H "Authorization: Bearer $(cat "$tmp/person.py.token")" "https://recipes.example.com/api/admin/users/$id")"; [ "$code" = 200 ] || fail "deleting a person: $code $(cut -c1-300 "$tmp/r")"
cp "$tmp/sam.token" "$tmp/person.py.token"; code="$(session)"; [ "$code" = 401 ] || fail "a deleted person keeps the session: $code"
echo "somebody who leaves: ok"
echo "recipe-stack gate passed"
