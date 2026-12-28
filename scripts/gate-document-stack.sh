#!/usr/bin/env bash
# document-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - the first person signs in with the generated password, has to choose a new one, and is an admin in Paperless-ngx,
#   - a document that this person uploads is found by its text, a wrong password is refused, a stranger sees nothing,
#   - a second person in the group "team" is no admin and does not see the document,
#   - people, passwords and the document survive a restart and an upgrade,
#   - a person who leaves the group paperless-admins in Keycloak is no admin after the next sign-in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/document-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-paperless-ngx --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=docs.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:docs.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls documents-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name docs.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in docs.example.com/accounts/login/ login.example.com/realms/documents/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [file title | group:<name>]: signs in to Paperless-ngx through Keycloak and prints
what the person is and sees. With a title, uploads a text file and waits until it can be found; with group:, makes a group."""
import html, http.cookiejar, json, re, socket, ssl, sys, time, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; job = sys.argv[5] if len(sys.argv) > 5 else ""
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.CookieJar()
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
D = "https://docs.example.com"
def get(url, data=None, **h):
    try: return web.open(u.Request(url, data, {"Referer": D + "/", **h}), timeout=90)
    except urllib.error.HTTPError as e: return e
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
page = get(D + "/accounts/login/").read().decode()
if 'type="password"' in page: sys.exit("the page offers a password form")
csrf = re.search(r'name="csrfmiddlewaretoken" value="([^"]+)"', page) or sys.exit("no sign-in form: " + page[:300])
r = get(D + "/accounts/oidc/keycloak/login/?next=/", p.urlencode({"csrfmiddlewaretoken": csrf[1]}).encode()); page = r.read().decode()
if "login.example.com" not in r.geturl(): sys.exit(f"Paperless-ngx did not send the person to Keycloak: {r.status} {r.geturl()} " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r = form(page, username=email, password=pw); page = r.read().decode()
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r = form(page, **{"password-new": new, "password-confirm": new}); page = r.read().decode()
if not r.geturl().startswith(D): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
def api(path, data=None, kind="application/json"):
    h = {"Accept": "application/json", "Content-Type": kind, "X-CSRFToken": next((c.value for c in jar if c.name.endswith("csrftoken")), "")}
    r = get(D + "/api/" + path, data, **h); b = r.read().decode()
    return r.status, json.loads(b) if b[:1] in '[{"' else b[:300]
me = api("profile/"); who = api("ui_settings/")
if me[0] != 200: sys.exit(f"not signed in: {r.geturl()} {me} {who}")
print("signed in", me[1]["email"], "admin" if api("users/")[0] == 200 else "no admin")
if job.startswith("group:"): print("group", api("groups/", json.dumps({"name": job[6:], "permissions": ["view_document", "add_document", "view_uisettings"]}).encode())[0])
elif job:
    b = "x" * 24
    body = f'--{b}\r\nContent-Disposition: form-data; name="title"\r\n\r\n{job}\r\n--{b}\r\nContent-Disposition: form-data; name="document"; filename="a.txt"\r\nContent-Type: text/plain\r\n\r\nInvoice for one lighthouse\r\n--{b}--\r\n'
    print("upload", api("documents/post_document/", body.encode(), "multipart/form-data; boundary=" + b))
    for _ in range(60):
        s, d = api("documents/?query=lighthouse")
        if s == 200 and d["count"]: print("found by its text"); break
        time.sleep(3)
s, d = api("documents/"); print("sees", sorted(x["title"] for x in d["results"]) if s == 200 else s)
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

first="$(kubectl get secret document-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nfirst@example.com admin\nfound by its text\nsees ['"'Lighthouse'"']')" first@example.com "$first" New-Documents-2026 Lighthouse
sees "group 201" first@example.com New-Documents-2026 - group:team
[ "$(curl -s -o /dev/null -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 https://docs.example.com/api/documents/)" = 401 ] || fail "a stranger reads documents"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/documents
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Office","groups":["team"],"credentials":[{"type":"password","value":"Sam-Documents-2026","temporary":false}]}'
sees "$(printf 'sam@example.com no admin\nsees []')" sam@example.com Sam-Documents-2026 -
echo "sign-in, document and groups: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
for d in paperless-ngx keycloak; do kubectl rollout status deployment/$r-$d --timeout=900s >/dev/null; done
answers
sees "sees ['Lighthouse']" first@example.com New-Documents-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set paperless-ngx.settings.PAPERLESS_TIME_ZONE=Asia/Amman --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-paperless-ngx --timeout=900s >/dev/null
answers
sees "$(printf 'first@example.com admin\nsees ['"'Lighthouse'"']')" first@example.com New-Documents-2026 -
[ "$(kubectl get secret document-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# the group in Keycloak decides at every sign-in
token
id="$(kc "$realm/users?username=first@example.com&exact=true" | jq -r '.[0].id')"; g="$(kc "$realm/groups?search=paperless-admins" | jq -r '.[0].id')"
kc -X DELETE "$realm/users/$id/groups/$g"
sees "first@example.com no admin" first@example.com New-Documents-2026 -
echo "document-stack gate passed"
