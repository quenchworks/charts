#!/usr/bin/env bash
# task-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a private
# certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody can sign up or sign in with a password at Vikunja itself,
#   - the first person signs in with the generated password, has to choose a new one, and is in the team of the group,
#   - a wrong password is refused, and a second person sees a project only after it is shared with the team,
#   - people, passwords and tasks survive a restart and an upgrade, and an open session stays open,
#   - a person who leaves the group in Keycloak does not see the project any more after the next sign-in, and somebody who is
#     disabled in Vikunja loses the open session.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/task-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs statefulset/$r-vikunja --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=tasks.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:tasks.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls task-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create secret generic task-stack-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name tasks.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in tasks.example.com/api/v1/info login.example.com/realms/tasks/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; 
  # Vikunja looks for Keycloak at its start and then about every minute; without it there is no button to sign in
  local n; for n in $(seq 1 60); do curl -fsS -m 10 --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 https://tasks.example.com/api/v1/info 2>/dev/null | jq -e '.auth.openid_connect.providers|length>0' >/dev/null && return; sleep 5; done; fail "Vikunja does not offer the sign-in"; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <email> <password> <new password or -> [share]: signs in to Vikunja through Keycloak as its web page does, and
prints the person's teams and whether the task of the gate is there. With share, first makes the project and shares it."""
import html, http.cookiejar, json, re, secrets, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, email, pw, new = sys.argv[1:5]; share = sys.argv[5:] == ["share"]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(http.cookiejar.CookieJar()))
W = "https://tasks.example.com"; token = ""
def get(url, data=None, **k):
    try: r = web.open(u.Request(url, data, **k), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def api(method, path, body=None):
    r, t = get(W + "/api/v1" + path, None if body is None else json.dumps(body).encode(), method=method, headers={"Content-Type": "application/json", **({"Authorization": "Bearer " + token} if token else {})})
    if r.status >= 300: sys.exit(f"{method} {path}: {r.status} {t[:300]}")
    return json.loads(t)
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), p.urlencode(fields).encode()) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
auth = api("GET", "/info")["auth"]
if auth["local"]["enabled"] or auth["local"].get("registration_enabled"): sys.exit(f"Vikunja has its own accounts: {auth['local']}")
one = auth["openid_connect"]["providers"][0]; back = f"{W}/auth/openid/{one['key']}"
r, page = get(one["auth_url"] + "?" + p.urlencode({"client_id": one["client_id"], "redirect_uri": back, "response_type": "code", "scope": one["scope"], "state": secrets.token_hex(8)}))
r, page = form(page, username=email, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(back): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
code = p.parse_qs(p.urlparse(r.geturl()).query)["code"][0]
token = api("POST", f"/auth/openid/{one['key']}/callback", {"code": code, "redirect_url": back, "scope": one["scope"]})["token"]
teams = api("GET", "/teams") or []
print("signed in", api("GET", "/user")["email"], "teams:", ", ".join(sorted(t["name"] for t in teams)) or "none")
if share:
    project = api("PUT", "/projects", {"title": "Harbour"})["id"]
    api("PUT", f"/projects/{project}/tasks", {"title": "Paint the lighthouse"})
    api("PUT", f"/projects/{project}/teams", {"team_id": next(t["id"] for t in teams), "permission": 1})
    print("shared the project")
print("sees the task" if any(t["title"] == "Paint the lighthouse" for t in api("GET", "/tasks") or []) else "no task")
open(sys.argv[0] + ".token", "w").write(token)
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H 'Content-Type: application/json' "$@"; }
for u in register login; do
  code="$(own -d '{"username":"stranger","email":"stranger@example.com","password":"Stranger-2026"}' https://tasks.example.com/api/v1/$u)"
  case "$code" in 4*) ;; *) fail "$u at Vikunja itself: $code" ;; esac
done
echo "only Keycloak signs people in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/tasks
first="$(kubectl get secret task-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Office","credentials":[{"type":"password","value":"Sam-Tasks-2026","temporary":false}]}'
sees "refused" first@example.com wrong-password -
sees "$(printf 'teams: everyone\nno task')" sam@example.com Sam-Tasks-2026 -
sees "$(printf 'new password asked\nfirst@example.com teams: everyone\nsees the task')" first@example.com "$first" New-Tasks-2026 share
sees "sees the task" sam@example.com Sam-Tasks-2026 -
echo "sign-in, tasks and teams: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status statefulset/$r-vikunja --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
code="$(own -H "Authorization: Bearer $(cat "$tmp/person.py.token")" https://tasks.example.com/api/v1/user)"; [ "$code" = 200 ] || fail "the restart signed people out: $code"
sees "sees the task" first@example.com New-Tasks-2026 -
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set vikunja.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
sees "$(printf 'teams: everyone\nsees the task')" first@example.com New-Tasks-2026 -
[ "$(kubectl get secret task-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
echo "upgrade: ok"

# the groups in Keycloak decide at every sign-in
token
kc -X DELETE "$realm/users/$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')/groups/$(kc "$realm/groups?search=everyone&exact=true" | jq -r '.[0].id')"
sees "$(printf 'teams: none\nno task')" sam@example.com Sam-Tasks-2026 -
session() { own -H "Authorization: Bearer $(cat "$tmp/person.py.token")" https://tasks.example.com/api/v1/user; }
before="$(session)"; id="$(kubectl exec $r-vikunja-0 -- vikunja user list 2>/dev/null | sed -n 's/[^0-9]*\([0-9]*\) .*sam@example.com.*/\1/p')"
kubectl exec $r-vikunja-0 -- vikunja user change-status "$id" --disable >/dev/null 2>&1
after="$(session)"; case "$before $after" in "200 4"*) ;; *) fail "a disabled person keeps the session: $before $after" ;; esac; echo "somebody who is disabled: ok"
echo "task-stack gate passed"
