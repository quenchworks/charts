#!/usr/bin/env bash
# bookmark-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - Karakeep takes no passwords and no sign-ups by password,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin,
#   - a wrong password is refused, and a second person is no admin and does not see the bookmark of the first,
#   - the search finds a bookmark, and people, passwords and bookmarks survive a restart and an upgrade; an open session stays open,
#   - somebody who is deleted in Karakeep loses the open session, and a disabled person cannot sign in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/bookmark-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-karakeep --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=bookmarks.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:bookmarks.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls bookmark-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic bookmark-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name bookmarks.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in bookmarks.example.com/api/health login.example.com/realms/bookmarks/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [save]: signs in to Karakeep through Keycloak as its web page does, and
prints the role of the person and whether the search finds the bookmark of the gate. With save, first makes the bookmark."""
import html, http.cookiejar, json, re, socket, ssl, sys, time, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; save = sys.argv[5:] == ["save"]
connect = socket.create_connection; jar = http.cookiejar.CookieJar()
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://bookmarks.example.com"
def get(url, data=None, **k):
    try: r = web.open(u.Request(url, data, **k), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def api(method, path, body=None):
    r, t = get(W + "/api" + path, None if body is None else json.dumps(body).encode(), method=method, headers={"Content-Type": "application/json", "Origin": W})
    if r.status >= 300: sys.exit(f"{method} {path}: {r.status} {t[:300]}")
    return json.loads(t)
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(api("POST", "/auth/sign-in/social", {"provider": "custom", "callbackURL": "/"})["url"])
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
session = api("GET", "/auth/get-session") or sys.exit("no session: " + r.geturl())
print("signed in", session["user"]["email"], session["user"]["role"])
if save: print("made", api("POST", "/v1/bookmarks", {"type": "text", "text": "The lighthouse keeper paints at dawn"})["id"])
for wait in range(30 if save else 1):   # a worker fills the index
    found = api("GET", "/v1/bookmarks/search?q=lighthouse")["bookmarks"]
    if found: break
    time.sleep(2)
print("finds the bookmark" if found else "no bookmark", len(api("GET", "/v1/bookmarks")["bookmarks"]))
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if c.domain.startswith("bookmarks")))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
for q in sign-up sign-in; do
  code="$(own -H 'Origin: https://bookmarks.example.com' -d '{"name":"Stranger","email":"stranger@example.com","password":"Stranger-2026"}' https://bookmarks.example.com/api/auth/$q/email)"
  [ "$code" = 403 ] || fail "$q with a password at Karakeep: $code $(cut -c1-300 "$tmp/r")"
done
echo "no passwords in Karakeep: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/bookmarks
first="$(kubectl get secret bookmark-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Reader","credentials":[{"type":"password","value":"Sam-Links-2026","temporary":false}]}'
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nfirst@example.com admin\nfinds the bookmark 1')" first@example.com "$first" New-Links-2026 save
sees "$(printf 'sam@example.com user\nno bookmark 0')" sam@example.com Sam-Links-2026 -
echo "sign-in, a bookmark and its search: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-karakeep --timeout=900s >/dev/null; answers; }
session() { own -H "Cookie: $(cat "$tmp/person.py.token")" https://bookmarks.example.com/api/v1/users/me; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
code="$(session)"; [ "$code" = 200 ] || fail "the restart signed people out: $code"
sees "$(printf 'first@example.com admin\nfinds the bookmark 1')" first@example.com New-Links-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set karakeep.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "$(printf 'first@example.com admin\nfinds the bookmark 1')" first@example.com New-Links-2026 -
[ "$(kubectl get secret bookmark-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

token
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
# somebody who leaves: off in Keycloak, then deleted in Karakeep
sees "sam@example.com user" sam@example.com Sam-Links-2026 -
session >/dev/null; id="$(jq -r .id "$tmp/r")"; cp "$tmp/person.py.token" "$tmp/sam.token"
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam@example.com Sam-Links-2026 -
sees "first@example.com admin" first@example.com New-Links-2026 -
code="$(own -H "Cookie: $(cat "$tmp/person.py.token")" -H 'Origin: https://bookmarks.example.com' -d "{\"json\":{\"userId\":\"$id\"}}" https://bookmarks.example.com/api/trpc/users.delete)"; [ "$code" = 200 ] || fail "deleting a person: $code $(cut -c1-300 "$tmp/r")"
cp "$tmp/sam.token" "$tmp/person.py.token"; code="$(session)"; [ "$code" = 401 ] || fail "a deleted person keeps the session: $code"
echo "somebody who leaves: ok"
echo "bookmark-stack gate passed"
