#!/usr/bin/env bash
# git-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - Gitea has no password form, and its own admin gets in with the generated password neither there nor at the API,
#   - the first person signs in with the generated password, has to choose a new one, and is an admin,
#   - git pushes and clones a private repository over https with a token, and a stranger does not see it,
#   - a second person is no admin, and sees the repository once a group in Keycloak puts them into the team,
#   - people, passwords and code survive a restart and an upgrade, and a restart works while Keycloak is down,
#   - leaving the groups takes the rights away at the next sign-in, and blocking an account in Gitea ends its token.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/git-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs statefulset/$r-gitea --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=git.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:git.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls git-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic git-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name git.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in git.example.com/api/healthz login.example.com/realms/git/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <user> <password> <new password or ->: signs in to Gitea through Keycloak as a browser does, and prints
what the person may do."""
import html, http.cookiejar, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, name, pw, new = sys.argv[1:5]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://git.example.com"
def get(url, data=None):
    try: r = web.open(u.Request(url, data), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def text(page): return re.sub(r"<(script|style).*?</\1>|<[^>]+>|\s+", " ", page, flags=re.S)[:400]
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + text(page))
r, page = get(W + "/acme/code")
if r.status == 200 and r.geturl() == W + "/acme/code": sys.exit("a stranger sees the repository")
r, page = get(W + "/user/oauth2/keycloak")
if not r.geturl().startswith("https://login.example.com/"): sys.exit(f"Gitea did not send the person to Keycloak: {r.status} {r.geturl()} {text(page)}")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
def opens(path): r, page = get(W + path); return r.status == 200 and r.geturl() == W + path
if not opens("/user/settings"): sys.exit(f"Gitea refused the sign-in: {r.status} {r.geturl()} {text(page)}")
print("signed in", name, "admin" if opens("/-/admin/users") else "no admin", "sees the code" if opens("/acme/code") else "sees no code")
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }
to() { curl -sS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
code() { to -o /dev/null -w '%{http_code}' "$@"; }
api=https://git.example.com/api/v1

own="$(kubectl get secret $r-gitea -o jsonpath='{.data.admin-password}' | base64 -d)"
to -L https://git.example.com/user/login > "$tmp/login.html"
if grep -q 'action="/user/login"' "$tmp/login.html"; then fail "Gitea shows its own password form"; fi
to -o /dev/null -c "$tmp/jar" -b "$tmp/jar" -d user_name=gitea_admin --data-urlencode "password=$own" https://git.example.com/user/login
[ "$(code -b "$tmp/jar" https://git.example.com/user/settings)" != 200 ] || fail "gitea_admin signs in with a password"
[ "$(code -u "gitea_admin:$own" $api/user)" = 401 ] || fail "the API takes a password"
echo "only Keycloak signs people in: ok"

first="$(kubectl get secret git-stack -o jsonpath='{.data.first-password}' | base64 -d)"
sees "refused" first wrong-password -
sees "$(printf 'new password asked\nsigned in first admin')" first "$first" New-Git-2026

# code: a token, a private repository of an organization, and git itself
pat() { kubectl exec $r-gitea-0 -c gitea -- gitea admin user generate-access-token --config /etc/gitea/app.ini --username "$1" --token-name "gate$RANDOM" --scopes all --raw | tail -1; }
key="$(pat first)"
do_api() { to -f -H "Authorization: token $key" -H 'Content-Type: application/json' "$@"; }
do_api $api/orgs -d '{"username":"acme","visibility":"private"}' >/dev/null || fail "no organization"
do_api $api/orgs/acme/teams -d '{"name":"Developers","permission":"write","includes_all_repositories":true,"units_map":{"repo.code":"write"}}' >/dev/null || fail "no team"
do_api $api/orgs/acme/repos -d '{"name":"code","private":true}' >/dev/null || fail "no repository"
g() { git -c http.sslCAInfo="$tmp/ca.crt" -c http.curloptResolve=git.example.com:18443:127.0.0.1 -c user.name=First -c user.email=first@example.com "$@"; }
export GIT_TERMINAL_PROMPT=0
url() { echo "https://$1:$2@git.example.com:18443/acme/code.git"; }
git init -q -b main "$tmp/src"; echo "42 Harbour Street" > "$tmp/src/address.txt"
g -C "$tmp/src" add address.txt; g -C "$tmp/src" commit -q -m "add the address"
g -C "$tmp/src" push -q "$(url first "$key")" main || fail "git push"
has_code() { rm -rf "$tmp/copy"; g clone -q "$(url "$1" "$2")" "$tmp/copy" 2>/dev/null && grep -q Harbour "$tmp/copy/address.txt"; }
has_code first "$key" || fail "git clone"
if has_code first New-Git-2026; then fail "git takes a password"; fi
echo "push and clone with a token: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/git
user() { kc "$realm/users?username=$1&exact=true" | jq -r '.[0].id'; }
group() { kc "$realm/groups?search=$1&exact=true" | jq -r '.[0].id'; }
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Office","credentials":[{"type":"password","value":"Sam-Git-2026","temporary":false}]}'
sees "signed in sam no admin sees no code" sam Sam-Git-2026 -
kc $realm/groups -d '{"name":"developers"}'
kc -X PUT "$realm/users/$(user sam)/groups/$(group developers)"
sees "signed in sam no admin sees the code" sam Sam-Git-2026 -
echo "sign-in and teams: ok"

kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
ready() { kubectl rollout status statefulset/$r-gitea --timeout=900s >/dev/null; kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; answers; }
ready
sees "signed in first admin sees the code" first New-Git-2026 -
has_code first "$key" || fail "the code after a restart"
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set gitea.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
ready
sees "signed in first admin sees the code" first New-Git-2026 -
[ "$(kubectl get secret git-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# git keeps working without Keycloak, and Gitea starts without it
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null; kubectl wait --for=delete pod -l app.kubernetes.io/instance=$r,app.kubernetes.io/name=keycloak --timeout=120s >/dev/null
kubectl delete pod $r-gitea-0 --wait >/dev/null; kubectl rollout status statefulset/$r-gitea --timeout=600s >/dev/null || fail "Gitea does not start without Keycloak"
for _ in $(seq 1 30); do [ "$(code https://git.example.com/api/healthz)" = 200 ] && break; sleep 2; done
has_code first "$key" || fail "no git while Keycloak is down"
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; ready
for _ in $(seq 1 60); do case "$(code https://git.example.com/user/oauth2/keycloak)" in 30?) break ;; esac; sleep 5; done
case "$(code https://git.example.com/user/oauth2/keycloak)" in 30?) echo "the sign-in came back by itself" ;; *) echo "the sign-in needs a restart of Gitea"; kubectl delete pod $r-gitea-0 --wait >/dev/null; ready ;; esac
echo "Keycloak down: ok"

# the groups in Keycloak decide at every sign-in
token
kc -X DELETE "$realm/users/$(user sam)/groups/$(group developers)"
sees "signed in sam no admin sees no code" sam Sam-Git-2026 -
samkey="$(pat sam)"; sam() { code -H "Authorization: token $samkey" $api/user; }
before="$(sam)"; source="$(do_api $api/users/sam | jq -r .source_id)"
do_api -X PATCH $api/admin/users/sam -d "{\"source_id\":$source,\"login_name\":\"$(user sam)\",\"prohibit_login\":true}" >/dev/null || fail "blocking the account"
case "$before $(sam)" in "200 4"*) echo "a blocked account: ok" ;; *) fail "a blocked account keeps its token: $before $(sam)" ;; esac
kc -X DELETE "$realm/users/$(user first)/groups/$(group admin)"
sees "signed in first no admin" first New-Git-2026 -
echo "git-stack gate passed"
