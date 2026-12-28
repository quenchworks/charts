#!/usr/bin/env bash
# sheets-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - Grist comes up by itself although Keycloak starts after it, shows no setup page and nothing without a sign-in,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin of Grist,
#   - a wrong password and an address that nobody verified are refused,
#   - a document computes a Python formula, and a second person reads and changes it only while it is shared,
#   - people, passwords and documents survive a restart and an upgrade; an open session stays open; a disabled person cannot sign in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/sheets-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs statefulset/$r-grist --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=sheets.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:sheets.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls sheets-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic sheets-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name sheets.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in sheets.example.com/status login.example.com/realms/sheets/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or ->: opens Grist, signs in on Keycloak's page, prints who Grist says it is, and
leaves the cookies of Grist in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:]
connect = socket.create_connection; jar = http.cookiejar.CookieJar()
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://sheets.example.com"
def get(url, data=None):
    try: r = web.open(u.Request(url, data), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/")
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
me = json.loads(get(W + "/api/session/access/active")[1])["user"]
if me.get("anonymous"): sys.exit(f"refused by Grist: {r.status} {r.geturl().split('?')[0]}")
print("signed in", me["email"], "as the admin" if me.get("isInstallAdmin") else "as a user")
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if "sheets" in c.domain))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
to="$(curl -sS -L -o /dev/null -w '%{url_effective}' --cacert "$tmp/ca.crt" -c "$tmp/jar" --connect-to ::127.0.0.1:18443 https://sheets.example.com/)"
case "$to" in https://login.example.com/realms/sheets/*) ;; *) fail "the start page leads to $to" ;; esac
code="$(own -d '{"name":"stranger"}' https://sheets.example.com/api/docs)"; case "$code" in 401|403) ;; *) fail "a stranger makes a document: $code $(cut -c1-300 "$tmp/r")" ;; esac
# the boot key of the log is a second way in, as the README says
key="$(kubectl logs statefulset/$r-grist | grep -o 'BOOT KEY: [^ ]*' | tail -1 | cut -d' ' -f3)"; [ -n "$key" ] || fail "no boot key in the log"
code="$(own -d '{"bootKey":"wrong","adminEmail":"first@example.com"}' https://sheets.example.com/boot/login)"; [ "$code" = 401 ] || fail "a wrong boot key: $code"
code="$(own -d "{\"bootKey\":\"$key\",\"adminEmail\":\"first@example.com\"}" https://sheets.example.com/boot/login)"; [ "$code" = 204 ] || fail "the boot key: $code $(cut -c1-300 "$tmp/r")"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/sheets
as() { local c="$1"; shift; own -H "Cookie: $(cat "$c")" "$@"; }
g=https://sheets.example.com/o/docs/api
first="$(kubectl get secret sheets-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":false,"enabled":true,"firstName":"Sam","lastName":"Keeper","credentials":[{"type":"password","value":"Sam-Things-2026","temporary":false}]}'
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "refused by Grist" sam@example.com Sam-Things-2026 -
sees "$(printf 'new password asked\nsigned in first@example.com as the admin')" first@example.com "$first" New-Things-2026
cp "$tmp/person.py.token" "$tmp/first.token"
kc -X PUT "$realm/users/$sam" -d '{"emailVerified":true}'
sees "signed in sam@example.com as a user" sam@example.com Sam-Things-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
echo "sign-in: ok"

# the first person makes a document; column H is the hostname that the formula sees: "gristland" is the gVisor sandbox
does() { local want="$1" who="$2" code; shift 2; code="$(as "$tmp/$who.token" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
does 200 first $g/orgs/current/workspaces; ws="$(jq -r '.[0].id' "$tmp/r")"
does 200 first -d '{"name":"Tide tables"}' $g/workspaces/$ws/docs; doc="$(jq -r . "$tmp/r")"; sheet=$g/docs/$doc
does 200 first -d '{"tables":[{"id":"Tides","columns":[{"id":"A","fields":{"type":"Numeric"}},{"id":"B","fields":{"type":"Numeric","isFormula":true,"formula":"$A * 6 + len(\"abc\")"}},{"id":"H","fields":{"type":"Text","isFormula":true,"formula":"__import__(\"os\").uname()[1]"}}]}]}' $sheet/tables
does 200 first -d '{"records":[{"fields":{"A":7}}]}' $sheet/tables/Tides/records
rows() { does 200 "$1" $sheet/tables/Tides/records; [ "$(jq -c '[.records[].fields | [.A,.B,.H]]' "$tmp/r")" = "$2" ] || fail "the rows for $1: $(cut -c1-300 "$tmp/r")"; }
rows first '[[7,45,"gristland"]]'
echo "a document with a formula: ok"

# shared with Sam
does 403 sam $sheet/tables/Tides/records
does 200 first -X PATCH -d '{"delta":{"users":{"sam@example.com":"editors"}}}' $sheet/access
sleep 6   # Grist remembers for five seconds who may read a document
does 200 sam -d '{"records":[{"fields":{"A":1}}]}' $sheet/tables/Tides/records
# an address can get a share before its first sign-in
does 200 first -X PATCH -d '{"delta":{"users":{"later@example.com":"viewers"}}}' $sheet/access
both='[[7,45,"gristland"],[1,9,"gristland"]]'
rows first "$both"
does 200 sam -X POST -d '{}' https://sheets.example.com/api/profile/apikey; samkey="$(cat "$tmp/r")"
echo "a shared document: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status statefulset/$r-grist --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
rows first "$both"   # with the session from before the restart
sees "signed in first@example.com as the admin" first@example.com New-Things-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set grist.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "signed in first@example.com as the admin" first@example.com New-Things-2026 -
rows first "$both"
[ "$(kubectl get secret sheets-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# somebody who leaves: off in Keycloak, then out of the document
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam@example.com Sam-Things-2026 -
rows sam "$both"   # the open session and the API key go on, so the README names the second step
api="$(own -H "Authorization: Bearer $samkey" $sheet/tables/Tides/records)"; [ "$api" = 200 ] || fail "Sam's API key: $api"
does 200 first -X PATCH -d '{"delta":{"users":{"sam@example.com":null}}}' $sheet/access
sleep 6
does 403 sam $sheet/tables/Tides/records
api="$(own -H "Authorization: Bearer $samkey" $sheet/tables/Tides/records)"; [ "$api" = 403 ] || fail "Sam's API key after the removal: $api"
echo "somebody who leaves: ok"
echo "sheets-stack gate passed"
