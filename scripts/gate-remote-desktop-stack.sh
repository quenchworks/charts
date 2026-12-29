#!/usr/bin/env bash
# remote-desktop-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a
# private certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything without a sign-in, and an ID token works once only,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin of Guacamole,
#   - the admin opens a telnet session through the browser tunnel, and what they type arrives at the server,
#   - a second person sees no connection until their group in Keycloak gets one, and cannot make or change any,
#   - somebody in Keycloak called "guacadmin", the admin of upstream, is a normal person,
#   - people, connections and rights survive a restart and an upgrade,
#   - Guacamole starts, and the first person gets in with the password from the Secret, while Keycloak is away,
#   - a disabled person cannot sign in, neither when Keycloak nor when Guacamole says so.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/remote-desktop-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-guacamole --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=desk.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:desk.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls guacamole-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name desk.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in desk.example.com/guacamole/ login.example.com/realms/desktop/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to Guacamole through Keycloak as a browser does, prints who
Guacamole says it is, and leaves the session token in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://desk.example.com/guacamole/"
def get(url, data=None):
    try: r = web.open(u.Request(url, data and p.urlencode(data).encode()), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), fields) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "api/ext/openid/login")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
idt = p.parse_qs(p.urlsplit(r.geturl()).fragment).get("id_token") or sys.exit("no ID token at " + r.geturl()[:300])
r, me = get(W + "api/tokens", {"id_token": idt[0]})
if r.status != 200: sys.exit(f"refused by Guacamole: {r.status} {me[:200]}")
if get(W + "api/tokens", {"id_token": idt[0]})[0].status == 200: sys.exit("the ID token works twice")
me = json.loads(me); open(sys.argv[0] + ".token", "w").write(me["authToken"])
r, rights = get(W + "api/session/data/postgresql/self/effectivePermissions?token=" + me["authToken"])
if r.status != 200: sys.exit(f"no account in the database: {r.status} {rights[:200]}")
print("signed in", me["username"], "admin" if "ADMINISTER" in json.loads(rights)["systemPermissions"] else "user")
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
w=https://desk.example.com/guacamole; db=$w/api/session/data/postgresql
code="$(own https://desk.example.com/)"; [ "$code" = 200 ] && grep 'url=guacamole/' "$tmp/r" >/dev/null || fail "the bare address does not lead to Guacamole: $code"
for u in connections users; do code="$(own $db/$u)"; [ "$code" = 403 ] || [ "$code" = 404 ] || fail "a stranger reads $u: $code"; done
code="$(own -d '' $w/api/tokens)"; [ "$code" = 403 ] && jq -e '.expected | map(.name) | index("username") and index("password")' "$tmp/r" >/dev/null || fail "no form to sign in: $code $(cut -c1-300 "$tmp/r")"
code="$(own -d 'username=guacadmin&password=guacadmin' $w/api/tokens)"; [ "$code" = 403 ] || fail "the default password of upstream: $code"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/desktop
first="$(kubectl get secret remote-desktop-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/groups -d '{"name":"Servers"}'
for v in sam guacadmin; do
  kc $realm/users -d "{\"username\":\"$v\",\"email\":\"$v@example.com\",\"emailVerified\":true,\"enabled\":true,\"firstName\":\"$v\",\"lastName\":\"Operator\",\"credentials\":[{\"type\":\"password\",\"value\":\"Desk-Work-2026\",\"temporary\":false}]}"
done
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
kc -X PUT "$realm/users/$sam/groups/$(kc $realm/groups | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com admin')" first@example.com "$first" New-Desk-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam user" sam Desk-Work-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
sees "signed in guacadmin user" guacadmin Desk-Work-2026 -
echo "sign-in: ok"

does() { local want="$1" who="$2" code; shift 2; code="$(own -H "Guacamole-Token: $(cat "$tmp/$who.token")" -H 'Content-Type: application/json' "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
# a telnet server that greets and logs what arrives
kubectl run machine --image=ghcr.io/quenchworks/images/python:3.13 --port=2323 --command -- python3 -uc '
import socketserver
class H(socketserver.BaseRequestHandler):
    def handle(s):
        s.request.sendall(b"Welcome to the machine\r\n")
        while d := s.request.recv(999): print("got", "".join(chr(c) for c in d if 96 < c < 123), flush=True)
socketserver.ThreadingTCPServer(("", 2323), H).serve_forever()' >/dev/null
kubectl expose pod machine --port=2323 >/dev/null; kubectl wait --for=condition=Ready pod/machine --timeout=180s >/dev/null
machine='{"parentIdentifier":"ROOT","name":"Machine","protocol":"telnet","parameters":{"hostname":"machine","port":"2323"},"attributes":{}}'
does 200 first -d "$machine" $db/connections; conn="$(jq -r .identifier "$tmp/r")"
cat > "$tmp/desk.py" <<'P'
"""desk.py <ca> <session token> <connection> <text>: opens the connection through Guacamole's tunnel, as the page does, and types."""
import http.client, ssl, socket, sys, time, urllib.parse as p
ca, tok, conn, text = sys.argv[1:]
ctx = ssl.create_default_context(cafile=ca)
def ask(method, path, body=None, **h):
    c = http.client.HTTPSConnection("desk.example.com", context=ctx, timeout=60)
    c.sock = ctx.wrap_socket(socket.create_connection(("127.0.0.1", 18443), 60), server_hostname="desk.example.com")
    c.request(method, "/guacamole/tunnel?" + path, body, h); return c.getresponse()
r = ask("POST", "connect", p.urlencode({"token": tok, "GUAC_DATA_SOURCE": "postgresql", "GUAC_ID": conn, "GUAC_TYPE": "c", "GUAC_WIDTH": 800, "GUAC_HEIGHT": 600, "GUAC_DPI": 96}),
        **{"Content-Type": "application/x-www-form-urlencoded"})
uid = r.read().decode()
if r.status != 200: sys.exit(f"refused: {r.status} {r.headers.get('Guacamole-Error-Message')}")
h = {"Guacamole-Tunnel-Token": r.headers["Guacamole-Tunnel-Token"]}
screen = ask("GET", f"read:{uid}:0", **h); got = b""
while b"3.img," not in got and b"4.sync," not in got:
    d = screen.read1(65536)
    if not d: sys.exit(f"the screen ended: {got[:300]}")
    got += d
if b"5.error" in got: sys.exit(f"error: {got[:300]}")
time.sleep(2)
keys = "".join(f"3.key,{len(str(ord(c)))}.{ord(c)},1.{s};" for c in text for s in (1, 0))
r = ask("POST", f"write:{uid}", keys, **{"Content-Type": "application/octet-stream"}, **h); r.read()
if r.status != 200: sys.exit(f"typing: {r.status}")
time.sleep(2); print("typed", text)
P
desk() { python3 "$tmp/desk.py" "$tmp/ca.crt" "$(cat "$tmp/$1.token")" "$conn" "$2" 2>&1; }
types() { local out; out="$(desk "$1" "$2")" || fail "$1 has no screen: $out"; kubectl logs machine | sed 's/^got //' | tr -d '\n' | grep "$2" >/dev/null || fail "the machine did not get $2: $(kubectl logs machine | tail -20)"; }
types first amman
echo "a machine in the browser: ok"

does 200 sam $db/connections; [ "$(jq length "$tmp/r")" = 0 ] || fail "Sam sees a connection: $(cat "$tmp/r")"
if out="$(desk sam aqaba)"; then fail "Sam opens a machine without a right"; fi; echo "  $out"
does 403 sam -d "$machine" $db/connections
does 200 first -d '{"identifier":"Servers","attributes":{}}' $db/userGroups
does 204 first -X PATCH -d "[{\"op\":\"add\",\"path\":\"/connectionPermissions/$conn\",\"value\":\"READ\"}]" $db/userGroups/Servers/permissions
does 200 sam $db/connections; [ "$(jq -r '.[].name' "$tmp/r")" = Machine ] || fail "the group of Sam does not give the machine: $(cat "$tmp/r")"
types sam petra
does 403 sam -X DELETE $db/connections/$conn
does 403 sam $db/connections/$conn/parameters
echo "a second person: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-guacamole --timeout=900s >/dev/null; kubectl rollout status deployment/$r-guacamole-guacd --timeout=300s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
sees "signed in sam user" sam Desk-Work-2026 -; cp "$tmp/person.py.token" "$tmp/sam.token"
types sam jerash
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set guacamole.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
[ "$(kubectl get secret remote-desktop-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
sees "signed in first@example.com admin" first@example.com New-Desk-2026 -; cp "$tmp/person.py.token" "$tmp/first.token"
does 200 first $db/users; [ "$(jq -c 'keys' "$tmp/r")" = '["first@example.com","guacadmin","sam"]' ] || fail "the people: $(jq -c keys "$tmp/r")"
echo "upgrade: ok"

# Keycloak is away: Guacamole starts all the same, and the password from its Secret works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-guacamole >/dev/null; kubectl rollout status deployment/$r-guacamole --timeout=900s >/dev/null || fail "Guacamole does not start without Keycloak"
pw="$(kubectl get secret guacamole-db -o jsonpath='{.data.admin-password}' | base64 -d)"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $w/ 2>/dev/null || fail "no answer without Keycloak"
code="$(own --data-urlencode username=first@example.com --data-urlencode "password=$pw" $w/api/tokens)"; [ "$code" = 200 ] || fail "the password of the Secret: $code"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then disabled in Guacamole
sees "signed in sam user" sam Desk-Work-2026 -; cp "$tmp/person.py.token" "$tmp/sam.token"
sees "signed in first@example.com admin" first@example.com New-Desk-2026 -; cp "$tmp/person.py.token" "$tmp/first.token"
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Desk-Work-2026 -
does 200 sam $db/connections   # the README says so: an open session lives on
does 204 first -X PUT -d '{"username":"sam","disabled":true,"attributes":{}}' $db/users/sam
kubectl rollout restart deployment/$r-guacamole >/dev/null; restarted   # and a restart ends it
does 403 sam $db/connections
kc -X PUT "$realm/users/$sam" -d '{"enabled":true}'
out="$(person sam Desk-Work-2026 - || true)"; echo "  $out"; case "$out" in "signed in"*) fail "disabled in Guacamole, and still in" ;; esac
echo "somebody who leaves: ok"
echo "remote-desktop-stack gate passed"
