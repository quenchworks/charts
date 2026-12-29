#!/usr/bin/env bash
# library-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything or makes an account without Keycloak,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin of Kavita,
#   - the admin adds the books as a library and opens a page of one,
#   - a second person gets an account, sees no library until a role in Keycloak gives it, and manages or downloads only while a role says so,
#   - somebody without the role Login stays out,
#   - people, rights and books survive a restart and an upgrade,
#   - Kavita starts, and the admin gets in with the password from the Secret, while Keycloak is away,
#   - a person who is switched off in Keycloak cannot sign in, and an open session ends when its token runs out.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/library-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-kavita --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=books.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:books.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls kavita-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic library-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name books.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

# a volume with one comic of three pages
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: books }
spec: { accessModes: [ReadWriteOnce], resources: { requests: { storage: 100Mi } } }
---
apiVersion: v1
kind: Pod
metadata: { name: shelf }
spec:
  restartPolicy: Never
  volumes: [{ name: books, persistentVolumeClaim: { claimName: books } }]
  containers:
    - name: shelf
      image: ghcr.io/quenchworks/images/python:3.13
      volumeMounts: [{ name: books, mountPath: /media }]
      command:
        - python3
        - -c
        - |
          import os, struct, zipfile, zlib
          def png(c, w=200, h=300):
              part = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
              return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress((b"\0" + c * w) * h)) + part(b"IEND", b"")
          os.makedirs("/media/Petra Diaries")
          with zipfile.ZipFile("/media/Petra Diaries/Petra Diaries v01.cbz", "w") as z:
              for n, c in enumerate((b"\xc0\x40\x30", b"\x30\xc0\x40", b"\x30\x40\xc0")): z.writestr(f"{n:03}.png", png(c))
          os.system("chmod -R a+rX /media")
  securityContext: { runAsUser: 0 }
Y
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/shelf --timeout=180s >/dev/null || { kubectl logs shelf; exit 1; }

flags=(--set kavita.media.existingClaim=books -f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in books.example.com/api/health login.example.com/realms/library/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <who> <username> <password> <new password or ->: signs in to Kavita through Keycloak as a browser does,
prints who Kavita says it is, and leaves the cookies in <who>.jar beside this file, for curl."""
import html, http.cookiejar, json, os, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, who, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.MozillaCookieJar(os.path.join(os.path.dirname(sys.argv[0]), who + ".jar"))
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://books.example.com/"
def get(url, data=None):
    try: r = web.open(u.Request(url, data and p.urlencode(data).encode()), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page, re.I)
    return get(html.unescape(m[1]), fields) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "oidc/login?returnUrl=/home")
if not r.geturl().startswith("https://login."): sys.exit(f"no way to Keycloak: {r.status} {r.geturl()} {page[:200]}")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
# Keycloak hands over with a page that sends itself
hidden = {html.unescape(k): html.unescape(v) for k, v in re.findall(r'<input[^>]*name="([^"]+)"[^>]*value="([^"]*)"', page, re.I)}
if "code" not in hidden: sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip() + r.geturl()[:200])
r, page = form(page, **hidden)
r2, me = get(W + "api/Account")
if r2.status != 200 or not me: sys.exit(f"refused by Kavita: {r2.status} {p.unquote(r.geturl())} {me[:200]}")
me = json.loads(me); jar.save(ignore_discard=True, ignore_expires=True)
print("signed in", me["username"], me["email"], ",".join(sorted(me["roles"])))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
w=https://books.example.com; api=$w/api
# does <status> <who> <curl arguments>: a call with the session of that person, as the page makes it
does() { local want="$1" who="$2" code; shift 2; code="$(own -b "$tmp/$who.jar" -c "$tmp/$who.jar" -H 'Content-Type: application/json' "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
libraries() { does 200 "$1" $api/Library/libraries; jq -r '[.[].name] | join(",")' "$tmp/r"; }

for u in Library/libraries Users Settings; do code="$(own $api/$u)"; [ "$code" = 401 ] || fail "a stranger reads $u: $code"; done
code="$(own $api/Settings/oidc)"; jq -e '.enabled and .providerName == "Keycloak"' "$tmp/r" >/dev/null || fail "no Keycloak on the sign-in page: $code $(cut -c1-300 "$tmp/r")"
code="$(own -H 'Content-Type: application/json' -d '{"username":"stranger","email":"stranger@example.com","password":"A-Stranger-2026"}' $api/Account/register)"; [ "$code" = 400 ] || fail "a stranger makes an account: $code"
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/library
first="$(kubectl get secret library-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
people() { kc $realm/users -d "{\"username\":\"$1\",\"email\":\"$1@example.com\",\"emailVerified\":true,\"enabled\":true,\"firstName\":\"$1\",\"lastName\":\"Reader\",\"credentials\":[{\"type\":\"password\",\"value\":\"Books-Read-2026\",\"temporary\":false}]}"; kc "$realm/users?username=$1&exact=true" | jq -r '.[0].id'; }
sam="$(people sam)"; guest="$(people guest)"
readers="$(kc "$realm/groups" | jq -r '.[] | select(.name == "Readers") | .id')"
kc -X DELETE "$realm/users/$guest/groups/$readers"
# the second person comes first: the admin is made before anybody can sign in
sees "signed in sam sam@example.com Bookmark,Login" sam sam Books-Read-2026 -
sees "refused" guest guest Books-Read-2026 -
sees "refused" first first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in admin first@example.com Admin')" first first@example.com "$first" New-Books-2026
echo "sign-in: ok"

does 200 first -d '{"id":0,"name":"Comics","type":1,"folders":["/media"],"fileGroupTypes":[1],"excludePatterns":[],"includeInDashboard":true,"includeInSearch":true,"manageCollections":false,"manageReadingLists":false,"allowScrobbling":false,"allowMetadataMatching":false,"enableMetadata":true,"removePrefixForSortName":false,"inheritWebLinksFromFirstChapter":false,"metadataProvider":2}' $api/Library/create
series() { does 200 "$1" -d '{"statements":[],"combination":1,"limitTo":0,"sortOptions":{"sortField":1,"isAscending":true}}' "$api/Series/all-v2?PageNumber=1&PageSize=20"; jq -r '[.[].name] | join(",")' "$tmp/r"; }
n=0; until [ "$(series first)" = "Petra Diaries" ]; do n=$((n+1)); [ $n -lt 40 ] || fail "the comic is not in the library: $(cat "$tmp/r")"; sleep 3; done
does 200 first "$api/Series/volumes?seriesId=$(jq -r '.[0].id' "$tmp/r")"; chapter="$(jq -r '.[0].chapters[0].id' "$tmp/r")"
[ "$(jq -r '.[0].chapters[0].pages' "$tmp/r")" = 3 ] || fail "the comic does not have three pages: $(cat "$tmp/r")"
key() { does 200 "$1" $api/Account; jq -r '.authKeys[0].key // .apiKey' "$tmp/r"; }
reads() { own "$api/Reader/image?chapterId=$chapter&page=1&apiKey=$(key "$1")"; }
[ "$(reads first)" = 200 ] && file "$tmp/r" | grep -E 'image' >/dev/null || fail "no page: $(file "$tmp/r") $(head -c 300 "$tmp/r")"
echo "a book in the browser: ok"

[ -z "$(libraries sam)" ] || fail "Sam sees a library without a right: $(cat "$tmp/r")"
code="$(reads sam)"; [ "$code" != 200 ] || fail "Sam reads a page without a right"
kc $realm/roles -d '{"name":"library-Comics"}'
kc "$realm/groups/$readers/role-mappings/realm" -d "[$(kc $realm/roles/library-Comics)]"
sees "signed in sam sam@example.com Bookmark,Login" sam sam Books-Read-2026 -
[ "$(libraries sam)" = Comics ] || fail "the role does not give the library: $(cat "$tmp/r")"
[ "$(reads sam)" = 200 ] || fail "Sam gets no page"
does 401 sam $api/Settings
does 401 sam -d '{}' "$api/Library/scan?libraryId=1"
does 401 sam "$api/Download/chapter?chapterId=$chapter"
role() { kc -X "$1" "$realm/users/$sam/role-mappings/realm" -d "[$(kc "$realm/roles/$2")]"; }
role POST Download; role POST Admin
sees "signed in sam sam@example.com Admin,Bookmark,Download,Login" sam sam Books-Read-2026 -
does 200 sam "$api/Download/chapter?chapterId=$chapter"; unzip -tq "$tmp/r" >/dev/null || fail "the download is not the comic: $(file "$tmp/r")"
does 200 sam $api/Settings
role DELETE Admin; role DELETE Download
sees "signed in sam sam@example.com Bookmark,Login" sam sam Books-Read-2026 -
does 401 sam $api/Settings
does 401 sam "$api/Download/chapter?chapterId=$chapter"
echo "a second person: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-kavita --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
sees "signed in sam sam@example.com Bookmark,Login" sam sam Books-Read-2026 -
[ "$(series sam)" = "Petra Diaries" ] || fail "the comic is gone after a restart"
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set kavita.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
[ "$(kubectl get secret library-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
sees "signed in admin first@example.com Admin" first first@example.com New-Books-2026 -
does 200 first $api/Users; [ "$(jq -c 'map(.username) | sort' "$tmp/r")" = '["admin","sam"]' ] || fail "the people: $(cat "$tmp/r")"
[ "$(series first)" = "Petra Diaries" ] || fail "the comic is gone after the upgrade"
echo "upgrade: ok"

# Keycloak is away: Kavita starts all the same, and the password from its Secret works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-kavita >/dev/null; kubectl rollout status deployment/$r-kavita --timeout=900s >/dev/null || fail "Kavita does not start without Keycloak"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $api/health 2>/dev/null || fail "no answer without Keycloak"
pw="$(kubectl get secret $r-kavita -o jsonpath='{.data.admin-password}' | base64 -d)"
login() { own -H 'Content-Type: application/json' -d "{\"username\":\"admin\",\"password\":\"$1\"}" $api/Account/login; }
code="$(login wrong-password)"; [ "$code" = 401 ] || fail "a wrong password: $code"
code="$(login "$pw")"; [ "$code" = 200 ] || fail "the password from the Secret: $code"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak
token
kc -X PUT "$realm" -d '{"accessTokenLifespan":60}'
sees "signed in sam sam@example.com Bookmark,Login" sam sam Books-Read-2026 -
key="$(key sam)"; id="$(jq -r .id "$tmp/r")"
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" new sam Books-Read-2026 -
n=0; while code="$(own -b "$tmp/sam.jar" $api/Library/libraries)"; [ "$code" = 200 ]; do n=$((n+1)); [ $n -lt 30 ] || fail "the session of Sam lives on"; sleep 5; done
echo "  the open session ended after about $((n*5)) seconds: $code"
# the key for reader apps does not ask Keycloak: the README says to delete the person in Kavita too
code="$(own "$api/Reader/image?chapterId=$chapter&page=1&apiKey=$key")"; [ "$code" = 200 ] || fail "the README says that the key goes on working: $code"
sees "signed in admin first@example.com Admin" first first@example.com New-Books-2026 -
does 200 first -X DELETE "$api/Users/delete-user?userId=$id"
for u in "Reader/image?chapterId=$chapter&page=1&apiKey=$key" "Opds/$key"; do code="$(own "$api/$u")"; echo "  after the delete: $code"; [ "$code" != 200 ] || fail "the key of somebody deleted still opens $u"; done
echo "somebody who leaves: ok"
echo "library-stack gate passed"
