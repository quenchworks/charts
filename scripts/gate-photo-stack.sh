#!/usr/bin/env bash
# photo-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can create the first admin or sign in with a password at Immich itself, and Keycloak knows the phone app,
#   - the first person signs in with the generated password, has to choose a new one, and is an admin in Immich,
#   - a photo that this person uploads gets a thumbnail, a wrong password is refused, a stranger sees nothing,
#   - a second person is no admin and does not see the photo,
#   - people, passwords and the photo survive a restart and an upgrade,
#   - a person who leaves the group admin in Keycloak is no admin after the next sign-in.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/photo-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-immich --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=photos.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:photos.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls photos-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name photos.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in photos.example.com/api/server/ping login.example.com/realms/photos/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [photo]: signs in to Immich through Keycloak and prints what the person
is and sees. With a photo, uploads it and waits for its thumbnail."""
import html, http.cookiejar, json, re, socket, ssl, sys, time, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; photo = sys.argv[5] if len(sys.argv) > 5 else ""
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
I = "https://photos.example.com"
def get(url, data=None, **h):
    try: return web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: return e
def api(path, data=None, kind="application/json"):
    r = get(I + "/api/" + path, json.dumps(data).encode() if isinstance(data, dict) else data, **{"Content-Type": kind}); b = r.read()
    return r.status, json.loads(b) if b[:1] in (b"[", b"{") else b
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
s, d = api("oauth/authorize", {"redirectUri": I + "/auth/login"})
if s != 201 or not d["url"].startswith("https://login.example.com/"): sys.exit(f"Immich did not send the person to Keycloak: {s} {d}")
page = get(d["url"]).read().decode()
r = form(page, username=email, password=pw); page = r.read().decode()
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r = form(page, **{"password-new": new, "password-confirm": new}); page = r.read().decode()
if not r.geturl().startswith(I): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
s, d = api("oauth/callback", {"url": r.geturl()})
if s != 201: sys.exit(f"Immich refused the sign-in: {s} {d}")
s, me = api("users/me")
print("signed in", me["email"], "admin" if me["isAdmin"] and api("admin/users")[0] == 200 else "no admin")
if photo:
    b = "x" * 24; now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    body = "".join(f'--{b}\r\nContent-Disposition: form-data; name="{n}"\r\n\r\n{now}\r\n' for n in ("fileCreatedAt", "fileModifiedAt"))
    body += f'--{b}\r\nContent-Disposition: form-data; name="assetData"; filename="lighthouse.jpg"\r\nContent-Type: image/jpeg\r\n\r\n'
    s, d = api("assets", body.encode() + open(photo, "rb").read() + f"\r\n--{b}--\r\n".encode(), "multipart/form-data; boundary=" + b)
    print("upload", s, d)
    for _ in range(60):
        s, t = api(f"assets/{d['id']}/thumbnail?size=thumbnail")
        if s == 200 and len(t) > 100: print("has a thumbnail"); break
        time.sleep(3)
s, d = api("search/metadata", {})
print("sees", sorted(x["originalFileName"] for x in d["assets"]["items"]) if s == 200 else (s, d))
P
echo '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAoHBwgHBgoICAgLCgoLDhgQDg0NDh0VFhEYIx8lJCIfIiEmKzcvJik0KSEiMEExNDk7Pj4+JS5ESUM8SDc9Pjv/2wBDAQoLCw4NDhwQEBw7KCIoOzs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozv/wAARCAAwAEADASIAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAAAAQD/8QAFRABAQAAAAAAAAAAAAAAAAAAABL/xAAXAQEBAQEAAAAAAAAAAAAAAAAABQYE/8QAFhEBAQEAAAAAAAAAAAAAAAAAABMU/9oADAMBAAIRAxEAPwDKCFEEOvSnxTwQogg0kU8EKIINJFPBCiCDSRbwQoghm9K1BPBCiCDSQTwQogg0kE8EKIINJBvBCiCGb0rMU8EKIINJFPBCiCDSRTwQogg0kX//2Q==' | base64 -d > "$tmp/p.jpg"
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

immich() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "https://photos.example.com/api/$1" "${@:2}"; }

[ "$(immich auth/admin-sign-up -d '{"email":"stranger@example.com","password":"Stranger-2026","name":"X"}')" -ge 400 ] || fail "a stranger made the first admin"
[ "$(immich server/config)" = 200 ] && [ "$(jq .isInitialized "$tmp/r")" = true ] || fail "the web page shows the setup form: $(cat "$tmp/r")"
[ "$(immich server/features)" = 200 ] && [ "$(jq -c '[.oauth,.passwordLogin]' "$tmp/r")" = '[true,false]' ] || fail "sign-in methods: $(cat "$tmp/r")"
[ "$(immich oauth/authorize -d '{"redirectUri":"app.immich:///oauth-callback"}')" = 201 ] || fail "the phone app cannot start: $(cat "$tmp/r")"
app="$(curl -s --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$(jq -r .url "$tmp/r")")"
case "$app" in *'type="password"'*) ;; *) fail "Keycloak refuses the phone app" ;; esac
echo "only Keycloak signs people in: ok"

first="$(kubectl get secret photo-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nfirst@example.com admin\nhas a thumbnail\nsees ['"'lighthouse.jpg'"']')" first@example.com "$first" New-Photos-2026 "$tmp/p.jpg"
[ "$(immich search/metadata -d '{}')" = 401 ] || fail "a stranger reads photos"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/photos
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Family","credentials":[{"type":"password","value":"Sam-Photos-2026","temporary":false}]}'
sees "$(printf 'sam@example.com no admin\nsees []')" sam@example.com Sam-Photos-2026 -
echo "sign-in, photo and groups: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
for d in immich keycloak; do kubectl rollout status deployment/$r-$d --timeout=900s >/dev/null; done
answers
sees "sees ['lighthouse.jpg']" first@example.com New-Photos-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set immich.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
kubectl rollout status deployment/$r-immich --timeout=900s >/dev/null
answers
sees "$(printf 'first@example.com admin\nsees ['"'lighthouse.jpg'"']')" first@example.com New-Photos-2026 -
[ "$(kubectl get secret photo-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# the group in Keycloak decides at every sign-in
token
id="$(kc "$realm/users?username=first@example.com&exact=true" | jq -r '.[0].id')"; g="$(kc "$realm/groups?search=admin&exact=true" | jq -r '.[0].id')"
kc -X DELETE "$realm/users/$id/groups/$g"
sees "first@example.com no admin" first@example.com New-Photos-2026 -
echo "photo-stack gate passed"
