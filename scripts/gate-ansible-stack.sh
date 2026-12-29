#!/usr/bin/env bash
# ansible-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything or makes an account without a sign-in,
#   - the first person signs in with the generated password, has to choose a new one, and is the admin,
#   - Semaphore runs a playbook, a Bash script that gets a stored secret, and an OpenTofu configuration from a Git repository,
#   - a second person sees nothing until the admin adds them to the project, and then runs a task but changes nothing,
#   - people, tasks, secrets and tokens survive a restart and an upgrade,
#   - Semaphore starts, and "admin" signs in with the password from the Secret, while Keycloak is away,
#   - a disabled person cannot sign in, and once deleted in Semaphore reads nothing more.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/ansible-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-semaphore --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=ansible.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:ansible.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls ansible-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name ansible.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in ansible.example.com/api/ping login.example.com/realms/ansible/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <username> <password> <new password or ->: signs in to Semaphore through Keycloak as a browser does, prints
who Semaphore says it is, and leaves the session cookie in <this file>.token."""
import html, http.cookiejar, json, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.CookieJar()
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://ansible.example.com"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data, h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
r, page = get(W + "/api/auth/oidc/keycloak/login")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
r, me = get(W + "/api/user")
if r.status != 200: sys.exit(f"refused by Semaphore: {r.status} {me[:200]}")
me = json.loads(me)
print("signed in", me["email"], "admin" if me["admin"] else "user")
open(sys.argv[0] + ".token", "w").write("; ".join(f"{c.name}={c.value}" for c in jar if c.domain.startswith("ansible.")))
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
w=https://ansible.example.com
refused() { local what="$1" code; shift; code="$(own "$@")"; [ "$code" -ge 400 ] || fail "$what: $code $(cut -c1-300 "$tmp/r")"; }
refused "a stranger makes an account" -d '{"name":"stranger","username":"stranger","email":"stranger@example.com","password":"Stranger-2026"}' $w/api/users
refused "projects without a sign-in" $w/api/projects
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/ansible
first="$(kubectl get secret ansible-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
for v in sam:true; do
  kc $realm/users -d "{\"username\":\"${v%:*}\",\"email\":\"${v%:*}@example.com\",\"emailVerified\":${v#*:},\"enabled\":true,\"firstName\":\"${v%:*}\",\"lastName\":\"Operator\",\"credentials\":[{\"type\":\"password\",\"value\":\"Ops-Work-2026\",\"temporary\":false}]}"
done
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
sees "refused" first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com admin')" first@example.com "$first" New-Ops-2026
cp "$tmp/person.py.token" "$tmp/first.token"
sees "signed in sam@example.com user" sam Ops-Work-2026 -
cp "$tmp/person.py.token" "$tmp/sam.token"
echo "sign-in: ok"

does() { local want="$1" who="$2" code; shift 2; code="$(own -H "Cookie: $(cat "$tmp/$who.token")" "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }
does 200 first $w/api/users; [ "$(jq length "$tmp/r")" = 3 ] || fail "not admin, first and sam: $(cut -c1-500 "$tmp/r")"
samid="$(jq '.[]|select(.email=="sam@example.com").id' "$tmp/r")"

. scripts/semaphore-tasks.sh
echo "a playbook, a script and OpenTofu: ok"

does 200 sam $w/api/projects; [ "$(jq 'length' "$tmp/r")" = 0 ] || fail "Sam sees a project that nobody shared"
code="$(own -H "Cookie: $(cat "$tmp/sam.token")" $w/api/$p/templates)"; [ "$code" -ge 400 ] || fail "Sam reads the project by its number: $code"
does 204 first -d "{\"user_id\":$samid,\"role\":\"task_runner\"}" $w/api/$p/users
ran sam $script "bash says the secret arrived"
code="$(own -H "Cookie: $(cat "$tmp/sam.token")" -X DELETE $w/api/$p/templates/$play)"; [ "$code" = 403 ] || fail "Sam deletes a template: $code"
does 201 sam -d '{}' $w/api/user/tokens; key="$(jq -r .id "$tmp/r")"
reads() { [ "$(own -H "Authorization: Bearer $key" $w/api/projects)" = 200 ] && [ "$(jq -r '.[0].name' "$tmp/r")" = Servers ] || fail "Sam does not see the project with the token: $(cut -c1-300 "$tmp/r")"; }
reads
echo "a second person: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-semaphore --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
reads
sees "signed in first@example.com admin" first@example.com New-Ops-2026 -
cp "$tmp/person.py.token" "$tmp/first.token"; ran first $script "bash says the secret arrived"
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set semaphore.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
reads
[ "$(kubectl get secret ansible-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
ran first $script "bash says the secret arrived"
echo "upgrade: ok"

# Keycloak is away: Semaphore starts all the same, and the password from the Secret of Semaphore works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-semaphore >/dev/null; kubectl rollout status deployment/$r-semaphore --timeout=600s >/dev/null || fail "Semaphore does not start without Keycloak"
pw="$(kubectl get secret $r-semaphore -o jsonpath='{.data.admin-password}' | base64 -d)"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $w/api/ping 2>/dev/null || fail "no answer without Keycloak"
code="$(own -d "{\"auth\":\"admin\",\"password\":\"$pw\"}" $w/api/auth/login)"; [ "$code" = 204 ] || fail "the password of the Secret: $code"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then deleted in Semaphore
sees "signed in first@example.com admin" first@example.com New-Ops-2026 -
cp "$tmp/person.py.token" "$tmp/first.token"
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" sam Ops-Work-2026 -
reads   # the README says so: the token lives on
does 204 first -X DELETE $w/api/users/$samid
code="$(own -H "Authorization: Bearer $key" $w/api/projects)"; [ "$code" -ge 400 ] || fail "Sam still reads with the token: $code"
echo "somebody who leaves: ok"
echo "ansible-stack gate passed"
