#!/usr/bin/env bash
# design-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - the first person signs in with the generated password, has to choose a new one, and makes a project in Penpot,
#   - a wrong password is refused, a stranger sees nothing, and Penpot makes no account outside Keycloak,
#   - a second person from Keycloak gets an own account that does not see the project,
#   - people, passwords and the project survive a restart in which Penpot is up before Keycloak, and an upgrade.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/design-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-penpot --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=design.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:design.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls design-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name design.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in design.example.com/ login.example.com/realms/design/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [project]: signs in to Penpot through Keycloak and prints what the person sees."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
D = "https://design.example.com"
def get(url, data=None, **h):
    try: return web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: return e
def api(path, **body):
    r = get(D + path, json.dumps(body).encode(), **{"Content-Type": "application/json", "Accept": "application/json"})
    b = r.read().decode()
    if r.status >= 300: sys.exit(f"{path}: {r.status} {b[:300]}")
    return json.loads(b) if b else {}
rpc = lambda method, **body: api("/api/main/methods/" + method, **body)
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
to = api("/api/auth/oidc?provider=oidc", provider="oidc")
r = get(to.get("redirect-uri") or to.get("redirectUri") or sys.exit(f"Penpot did not send the person to Keycloak: {to}"))
r = form(r.read().decode(), username=email, password=pw); page = r.read().decode()
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r = form(page, **{"password-new": new, "password-confirm": new}); page = r.read().decode()
if not r.geturl().startswith(D): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
q = {k: v[0] for k, v in p.parse_qs(p.urlparse(r.geturl()).query).items()}
if q.get("screen") == "auth-register-validate":
    print("first visit"); rpc("register-profile", token=q["token"], fullname=q["fullname"])
elif q.get("screen") != "auth-verify-token": sys.exit(f"Penpot refused: {q}")
me = rpc("get-profile"); print("signed in", me.get("email"))
team = me.get("defaultTeamId") or me.get("default-team-id") or sys.exit(f"no team: {me}")
arg = "teamId" if "defaultTeamId" in me else "team-id"
if len(sys.argv) > 5: rpc("create-project", **{arg: team, "name": sys.argv[5]}); print("project made")
print("sees", sorted(x["name"] for x in rpc("get-projects", **{arg: team})))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local want="$1" out; shift; out="$(person "$@")" || true; echo "$out" | sed 's/^/  /'; case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; }

first="$(kubectl get secret design-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
out="$(person first@example.com "$first" New-Design-2026 "Spring campaign")" || fail "the first person cannot sign in: $out"
echo "$out" | sed 's/^/  /'
for want in "new password asked" "first visit" "signed in first@example.com" "'Spring campaign'"; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done

kc() { curl -sS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
rpc() { kc -o "$tmp/answer" -w '%{http_code}' -H 'Content-Type: application/json' -H 'Accept: application/json' -d "$2" "https://design.example.com/api/main/methods/$1"; }
code="$(rpc prepare-register-profile '{"fullname":"X","email":"x@example.com","password":"Stranger-2026"}')"
[ "$code" -ge 400 ] || fail "a stranger can register: $code $(head -c 300 "$tmp/answer")"
code="$(rpc login-with-password '{"email":"first@example.com","password":"New-Design-2026"}')"; kc "https://design.example.com/js/config.js" > "$tmp/config.js"
grep -q "login-disabled" "$tmp/answer" && [ "$code" -ge 400 ] || fail "Penpot's own password form is on: $code $(head -c 300 "$tmp/answer")"
case "$(cat "$tmp/config.js")" in *enable-login-with-password*) fail "the page offers the password form" ;; esac
code="$(rpc get-projects '{"team-id":"00000000-0000-0000-0000-000000000000"}')"
[ "$code" -ge 400 ] || fail "a stranger reads projects: $code"

admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
t="$(kc -f -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"
kc -f -H "Authorization: Bearer $t" -H 'Content-Type: application/json' https://login.example.com/admin/realms/design/users \
  -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Designer","credentials":[{"type":"password","value":"Sam-Designer-2026","temporary":false}]}'
sees "signed in sam@example.com" sam@example.com Sam-Designer-2026 -
out="$(person sam@example.com Sam-Designer-2026 -)" || fail "Sam's second visit: $out"
case "$out" in *"first visit"*|*"Spring campaign"*) fail "Sam's second visit: $out" ;; esac
echo "sign-in, project and strangers: ok"

# Penpot reads its sign-in server at the start, so let it start without one
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null; kubectl wait --for=delete pod -l "app.kubernetes.io/name=keycloak" --timeout=180s >/dev/null
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
kubectl rollout status deployment/$r-penpot --timeout=600s >/dev/null
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; kubectl rollout status deployment/$r-keycloak --timeout=600s >/dev/null
answers
sees "'Spring campaign'" first@example.com New-Design-2026 -
echo "restart, Penpot first: ok"
helm upgrade $r "$chart" "${flags[@]}" --set penpot.settings.PENPOT_OIDC_NAME_ATTR=name --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-penpot --timeout=600s >/dev/null
answers
sees "'Spring campaign'" first@example.com New-Design-2026 -
[ "$(kubectl get secret design-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "design-stack gate passed"
