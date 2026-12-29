#!/usr/bin/env bash
# helpdesk-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - the first person signs in with the generated password, has to choose a new one, and is an admin in Zammad,
#   - that person opens a ticket; a wrong password is refused, and a stranger sees nothing,
#   - a second person from Keycloak gets a customer account that does not see the ticket,
#   - people, passwords and the ticket survive a restart and an upgrade, and the setup wizard is closed.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/helpdesk-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; for c in setup railsserver; do kubectl logs deploy/$r-zammad -c $c --tail 25 | cut -c1-300 || true; done; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=help.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:help.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls helpdesk-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic company-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name help.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" --set zammad.caCertificates.existingSecret=company-ca "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in help.example.com/api/v1/signshow login.example.com/realms/helpdesk/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [ticket title]: signs in to Zammad through Keycloak and prints what the person sees."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse, urllib.request as u
ca, email, pw, new = sys.argv[1:5]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
Z = "https://help.example.com"
def get(url, data=None, **h):
    h.setdefault("X-Browser-Fingerprint", "gate")  # as Zammad's own page
    try: return web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: return e
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), urllib.parse.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
token = get(Z + "/api/v1/signshow").headers["CSRF-TOKEN"]
r = get(Z + "/auth/openid_connect", urllib.parse.urlencode({"authenticity_token": token}).encode())
page = r.read().decode()
if "login.example.com" not in r.geturl(): sys.exit(f"Zammad did not send the person to Keycloak: {r.status} {r.geturl()} {page[:300]}")
r = form(page, username=email, password=pw); page = r.read().decode()
if "password-new" in page: 
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r = form(page, **{"password-new": new, "password-confirm": new}); page = r.read().decode()
if not r.geturl().startswith(Z): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
me = json.load(get(Z + "/api/v1/users/me?expand=true")); print("signed in", me.get("email"), sorted(me.get("roles", [])))
if len(sys.argv) > 5:
    token = get(Z + "/api/v1/signshow").headers["CSRF-TOKEN"]
    t = json.load(get(Z + "/api/v1/tickets", json.dumps({"title": sys.argv[5], "group": "Users", "customer_id": me["id"], "article": {"body": "hello", "type": "note", "internal": False}}).encode(), **{"Content-Type": "application/json", "X-CSRF-Token": token}))
    print("ticket made", t.get("id") or t)
print("sees", sorted(t["title"] for t in json.load(get(Z + "/api/v1/tickets"))))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
# Tried three times: right after a rollout the ingress may still send one of the sign-in's requests to the old Pod.
sees() {
  local want="$1" out; shift
  for _ in 1 2 3; do
    out="$(person "$@")" || true; echo "$out" | sed 's/^/  /'
    case "$out" in *"$want"*) return 0 ;; esac
    sleep 10
  done
  fail "expected: $want"
}

first="$(kubectl get secret helpdesk-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
out="$(person first@example.com "$first" New-Helpdesk-2026 "Printer is on fire")" || fail "the first person cannot sign in: $out"
echo "$out" | sed 's/^/  /'
for want in "new password asked" "signed in first@example.com ['Admin', 'Agent']" "ticket made" "'Printer is on fire'"; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done
for p in tickets getting_started; do [ "$(curl -s -o /dev/null -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://help.example.com/api/v1/$p")" = 403 ] || fail "a stranger gets in: $p"; done

admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
t="$(kc -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"
kc -H "Authorization: Bearer $t" -H 'Content-Type: application/json' https://login.example.com/admin/realms/helpdesk/users \
  -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Customer","credentials":[{"type":"password","value":"Sam-Customer-2026","temporary":false}]}'
sees "signed in sam@example.com ['Customer']" sam@example.com Sam-Customer-2026 -
sees "sees []" sam@example.com Sam-Customer-2026 -
echo "sign-in, ticket and roles: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
for d in zammad keycloak; do kubectl rollout status deployment/$r-$d --timeout=900s >/dev/null; done
answers
sees "'Printer is on fire'" first@example.com New-Helpdesk-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set zammad.settings.product_name=Desk --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-zammad --timeout=900s >/dev/null
answers
sees "'Printer is on fire'" first@example.com New-Helpdesk-2026 -
[ "$(kubectl get secret helpdesk-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "helpdesk-stack gate passed"
