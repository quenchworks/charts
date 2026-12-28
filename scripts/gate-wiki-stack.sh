#!/usr/bin/env bash
# wiki-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - a stranger sees nothing, and nobody signs in with a password at BookStack itself, admin@admin.com neither,
#   - the first person signs in with the generated password, has to choose a new one, is an admin and writes a page,
#   - a wrong password is refused, and a second person reads the page but can neither write nor open the settings,
#   - people, passwords and the page survive a restart and an upgrade,
#   - a person who joins the group editor in Keycloak writes after the next sign-in, and one who leaves admin is no admin.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/wiki-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-bookstack --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=wiki.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:wiki.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls wiki-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic wiki-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name wiki.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in wiki.example.com/status login.example.com/realms/wiki/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [page]: signs in to BookStack through Keycloak as a browser does, and
prints what the person may do and whether the page is there. With a page name, writes it first."""
import html, http.cookiejar, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; title = sys.argv[5] if len(sys.argv) > 5 else ""
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://wiki.example.com"
def get(url, data=None):
    try: r = web.open(u.Request(url, data), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def text(page): return re.sub(r"<(script|style).*?</\1>|<[^>]+>|\s+", " ", page, flags=re.S)[:400]
def post(url, page, **fields):
    t = re.search(r'name="_token"[^>]*value="([^"]+)"', page) or sys.exit("no form token: " + text(page))
    return get(url, p.urlencode({"_token": t[1], **fields}).encode())
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + text(page))
r, page = get(W + "/")
if not r.geturl().startswith(W + "/login"): sys.exit(f"a stranger gets in: {r.geturl()}")
r, page = post(W + "/oidc/login", page)
if not r.geturl().startswith("https://login.example.com/"): sys.exit(f"BookStack did not send the person to Keycloak: {r.status} {r.geturl()} {text(page)}")
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
if "/login" in r.geturl(): sys.exit(f"BookStack refused the sign-in: {text(page)}")
def opens(path): r, page = get(W + path); return r.status == 200 and r.geturl() == W + path
print("signed in", email, "writes" if opens("/create-book") else "only reads", "admin" if opens("/settings/features") and opens("/settings/users") else "no admin")
if title:
    r, page = post(W + "/books", get(W + "/create-book")[1], name="Gate book"); book = r.geturl()
    r, page = get(book + "/create-page")
    r, page = post(r.geturl(), page, name=title, html="<p>42 Harbour Street</p>", summary="")
    print("wrote", r.status, r.geturl())
r, page = get(W + "/books/gate-book/page/lighthouse")
print("sees the page" if r.status == 200 and "42 Harbour Street" in page else f"no page: {r.status}")
r, page = post(W + "/logout", get(W + "/")[1])
print("signed out" if get(W + "/books")[0].geturl().startswith(W + "/login") else f"still signed in: {r.geturl()}")
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

# the password form: BookStack's own first account gets in neither with the known nor with the generated password
wiki() { curl -s -b "$tmp/jar" -c "$tmp/jar" -o "$tmp/r" -w '%{http_code} %{redirect_url}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://wiki.example.com/$1" "${@:2}"; }
for pw in password "$(kubectl get secret $r-bookstack -o jsonpath='{.data.admin-password}' | base64 -d)"; do
  wiki login >/dev/null; t="$(sed -n 's/.*name="_token"[^>]*value="\([^"]*\)".*/\1/p' "$tmp/r" | sed -n 1p)"; [ -n "$t" ] || fail "no form token"
  wiki login --data-urlencode "_token=$t" -d email=admin@admin.com --data-urlencode "password=$pw" >/dev/null
  case "$(wiki books)" in "302 https://wiki.example.com/login"*) ;; *) fail "admin@admin.com signs in" ;; esac
done
echo "only Keycloak signs people in: ok"

first="$(kubectl get secret wiki-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nfirst@example.com writes admin\nsees the page\nsigned out')" first@example.com "$first" New-Wiki-2026 Lighthouse

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/wiki
user() { kc "$realm/users?username=$1&exact=true" | jq -r '.[0].id'; }
group() { kc "$realm/groups?search=$1&exact=true" | jq -r '.[0].id'; }
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Office","credentials":[{"type":"password","value":"Sam-Wiki-2026","temporary":false}]}'
sees "$(printf 'sam@example.com only reads no admin\nsees the page')" sam@example.com Sam-Wiki-2026 -
echo "sign-in, page and groups: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
for d in bookstack keycloak; do kubectl rollout status deployment/$r-$d --timeout=900s >/dev/null; done
answers
sees "sees the page" first@example.com New-Wiki-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set bookstack.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-bookstack --timeout=900s >/dev/null
answers
sees "$(printf 'first@example.com writes admin\nsees the page')" first@example.com New-Wiki-2026 -
[ "$(kubectl get secret wiki-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# the groups in Keycloak decide at every sign-in
token
kc -X PUT "$realm/users/$(user sam)/groups/$(group editor)"
sees "sam@example.com writes no admin" sam@example.com Sam-Wiki-2026 -
kc -X DELETE "$realm/users/$(user first@example.com)/groups/$(group admin)"
sees "first@example.com only reads no admin" first@example.com New-Wiki-2026 -
kc -X DELETE "$realm/users/$(user sam)/groups/$(group editor)"; kc -X DELETE "$realm/users/$(user sam)/groups/$(group viewer)"
sees "$(printf 'sam@example.com only reads no admin\nno page: 404')" sam@example.com Sam-Wiki-2026 -
echo "wiki-stack gate passed"
