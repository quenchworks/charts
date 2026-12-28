#!/usr/bin/env bash
# budget-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - Actual comes up by itself although Keycloak starts after it, and nobody can choose a server password or use one,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin of Actual,
#   - a second person sees a budget only while it is shared,
#   - people, passwords, sessions and budgets survive a restart and an upgrade,
#   - a disabled person cannot sign in, and once deleted in Actual reads nothing with an open session.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/budget-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-actual --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=budget.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:budget.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls budget-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic budget-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name budget.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in budget.example.com/health login.example.com/realms/budget/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to Actual through Keycloak as its web page does, prints who
Actual says it is, and leaves the session in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://budget.example.com"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, t = get(W + "/account/login", json.dumps({"loginMethod": "openid", "returnUrl": W}).encode(), **{"Content-Type": "application/json"})
r, page = get(json.loads(t)["data"]["returnUrl"])
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
token = p.parse_qs(p.urlparse(r.geturl()).query).get("token") or sys.exit(f"refused by Actual: {r.status} {page[:200]}")
me = json.loads(get(W + "/account/validate", **{"X-ACTUAL-TOKEN": token[0]})[1])["data"]
print("signed in", me["userName"], me["permission"])
open(sys.argv[0] + ".token", "w").write(token[0])
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
w=https://budget.example.com
own $w/account/needs-bootstrap >/dev/null; jq -ce '.data | {bootstrapped, loginMethod, methods: [.availableLoginMethods[].method]}' "$tmp/r" | tee "$tmp/how"
[ "$(cat "$tmp/how")" = '{"bootstrapped":true,"loginMethod":"openid","methods":["openid"]}' ] || fail "the sign-in is not set up"
code="$(own -d '{"password":"Stranger-2026"}' $w/account/bootstrap)"; [ "$code" = 400 ] || fail "a stranger chooses the server password: $code $(cut -c1-300 "$tmp/r")"
own -d '{"loginMethod":"password","password":"Stranger-2026"}' $w/account/login >/dev/null; jq -e '.data.token == null' "$tmp/r" >/dev/null || fail "a sign-in with a password"
code="$(own $w/sync/list-user-files)"; [ "$code" = 401 ] || fail "the budgets without a sign-in: $code"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/budget
as() { local c="$1"; shift; own -H "X-ACTUAL-TOKEN: $(cat "$c")" "$@"; }
first="$(kubectl get secret budget-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","enabled":true,"firstName":"Sam","lastName":"Keeper","credentials":[{"type":"password","value":"Sam-Budget-2026","temporary":false}]}'
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com ADMIN')" first@example.com "$first" New-Budget-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam BASIC" sam Sam-Budget-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
echo "sign-in: ok"

does() { local want="$1" who="$2" code; shift 2; code="$(as "$tmp/$who.token" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
budgets() { does 200 "$1" $w/sync/list-user-files; [ "$(jq -c '[.data[].name] | sort' "$tmp/r")" = "$2" ] || fail "the budgets of $1: $(cut -c1-300 "$tmp/r")"; }
upload() { code="$(curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "X-ACTUAL-TOKEN: $(cat "$tmp/$1.token")" -H 'Content-Type: application/encrypted-file' \
  -H "x-actual-file-id: $2" -H "x-actual-name: $3" -H 'x-actual-format: 2' --data-binary "money of $3" $w/sync/upload-user-file)"; [ "$code" = 200 ] || fail "the upload: $code $(cut -c1-300 "$tmp/r")"; }
upload first home-budget Home; upload sam sam-budget Sams
budgets first '["Home","Sams"]'   # the admin sees everybody's budgets
budgets sam '["Sams"]'
code="$(as "$tmp/sam.token" -H 'x-actual-file-id: home-budget' $w/sync/download-user-file)"; [ "$code" = 403 ] || fail "Sam reads a budget that is not shared: $code"
does 200 sam $w/account/validate; id="$(jq -r .data.userId "$tmp/r")"
does 200 first -d "{\"fileId\":\"home-budget\",\"userId\":\"$id\"}" $w/admin/access
budgets sam '["Home","Sams"]'
does 200 sam -H 'x-actual-file-id: home-budget' $w/sync/download-user-file; [ "$(cat "$tmp/r")" = "money of Home" ] || fail "the shared budget has other content"
echo "a shared budget: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-actual --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
budgets sam '["Home","Sams"]'   # with the session from before the restart
sees "signed in first@example.com ADMIN" first@example.com New-Budget-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set actual.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "signed in first@example.com ADMIN" first@example.com New-Budget-2026 -
budgets sam '["Home","Sams"]'
[ "$(kubectl get secret budget-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# somebody who leaves: off in Keycloak, then deleted in Actual
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Sam-Budget-2026 -
budgets sam '["Home","Sams"]'   # the open session goes on, so the README names the second step
does 200 first -X DELETE -d "{\"ids\":[\"$id\"]}" $w/admin/users
code="$(as "$tmp/sam.token" -H 'x-actual-file-id: home-budget' $w/sync/download-user-file)"; [ "$code" != 200 ] || fail "Sam still reads the shared budget"
echo "Sam after the removal: $code"
budgets first '["Home","Sams"]'
echo "somebody who leaves: ok"
echo "budget-stack gate passed"
