#!/usr/bin/env bash
# error-tracking-stack gate, on the current kind cluster. Both addresses go through ingress-nginx with a certificate from a
# private certificate authority, and the sign-in goes through Keycloak's own pages. Passes when:
#   - nobody reads anything or makes an account without Keycloak,
#   - the first person signs in with the generated password, has to choose a new one, and owns the organization,
#   - an error sent with a Sentry SDK becomes an issue, and one with a wrong key does not,
#   - a second person joins as a member, sees the issue, and cannot make a project or change roles,
#   - people, roles and issues survive a restart and an upgrade,
#   - GlitchTip starts, and the owner gets in with the password from the Secret, while Keycloak is away,
#   - a person who is off in Keycloak cannot sign in, and one who is removed in GlitchTip loses the issues at once.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/error-tracking-stack; r=rtest; pf=""; tmp="$(mktemp -d)"
trap 'kill $pf 2>/dev/null || true' EXIT
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deployment/$r-glitchtip --all-containers --tail 40 | cut -c1-300 || true; kubectl logs deploy/$r-keycloak --tail 25 | cut -c1-300 || true; exit 1; }
[ -d "$chart/charts" ] || helm dependency update "$chart" >/dev/null

# a private authority, one certificate for both hosts
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=Company CA" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=errors.example.com" -keyout "$tmp/tls.key" -out "$tmp/tls.csr" 2>/dev/null
openssl x509 -req -in "$tmp/tls.csr" -CA "$tmp/ca.crt" -CAkey "$tmp/ca.key" -CAcreateserial -days 30 -out "$tmp/tls.crt" \
  -extfile <(printf "subjectAltName=DNS:errors.example.com,DNS:login.example.com\nauthorityKeyIdentifier=keyid\n") 2>/dev/null
kubectl create secret tls glitchtip-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl create configmap company-ca --from-file=ca.crt="$tmp/ca.crt"
helm install ingress oci://ghcr.io/quenchworks/charts/ingress-nginx --wait --timeout 5m >/dev/null
class="$(kubectl get ingressclass -o jsonpath='{.items[0].metadata.name}')"
# inside the cluster, both hosts lead to the Ingress, as public DNS would
kubectl -n kube-system get configmap coredns -o json | jq '.data.Corefile |= sub("ready\n"; "ready\n    rewrite name errors.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n    rewrite name login.example.com ingress-ingress-nginx-controller.default.svc.cluster.local\n")' | kubectl apply -f - >/dev/null 2>&1
kubectl -n kube-system rollout restart deployment/coredns >/dev/null; kubectl -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null

flags=(-f "$chart/ci/default-values.yaml" --set ingress.className="$class" "$@")
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
kubectl port-forward svc/ingress-ingress-nginx-controller 18443:443 >/dev/null 2>&1 & pf=$!
# a ready Pod takes the Ingress a moment to notice
answers() { local u; for u in errors.example.com/_health/ login.example.com/realms/errors/.well-known/openid-configuration; do
  curl -fsS -m 10 -o /dev/null --retry 60 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "https://$u" 2>/dev/null || fail "no answer from $u"; done; }
answers

cat > "$tmp/person.py" <<'P'
"""person.py <ca> <who> <username> <password> <new password or ->: signs in to GlitchTip through Keycloak as a browser does,
prints who GlitchTip says it is, and leaves the cookies in <who>.jar beside this file, for curl."""
import html, http.cookiejar, json, os, re, socket, ssl, sys, urllib.error, urllib.parse as p, urllib.request as u
ca, who, name, pw, new = sys.argv[1:]
connect = socket.create_connection
socket.create_connection = lambda a, *x, **k: connect(("127.0.0.1", 18443) if a[0].endswith(".example.com") else a, *x, **k)
jar = http.cookiejar.MozillaCookieJar(os.path.join(os.path.dirname(sys.argv[0]), who + ".jar"))
web = u.build_opener(u.HTTPSHandler(context=ssl.create_default_context(cafile=ca)), u.HTTPCookieProcessor(jar))
W = "https://errors.example.com/"
def get(url, data=None, **h):
    try: r = web.open(u.Request(url, data and p.urlencode(data).encode(), h), timeout=90)
    except urllib.error.HTTPError as e: r = e
    return r, r.read().decode(errors="replace")
def form(page, **fields):
    m = re.search(r'<form[^>]*action="([^"]+)"', page)
    return get(html.unescape(m[1]), fields) if m else sys.exit("no form: " + re.sub(r"<[^>]+>|\s+", " ", page)[:300])
get(W + "_allauth/browser/v1/config")
csrf = next(c.value for c in jar if c.name == "csrftoken")
r, page = get(W + "_allauth/browser/v1/auth/provider/redirect",
              {"provider": "keycloak", "process": "login", "callback_url": "/auth/keycloak", "csrfmiddlewaretoken": csrf}, Referer=W, Origin=W[:-1])
if not r.geturl().startswith("https://login."): sys.exit(f"no way to Keycloak: {r.status} {r.geturl()} {page[:200]}")
r, page = form(page, username=name, password=pw)
if "password-new" in page:
    if new == "-": sys.exit("Keycloak asks for a new password")
    print("new password asked"); r, page = form(page, **{"password-new": new, "password-confirm": new})
if not r.geturl().startswith(W): sys.exit("refused: " + " ".join(re.findall(r'(?:input-error|kc-feedback-text)[^>]*>\s*([^<]+)', page)).strip())
r, me = get(W + "api/0/users/me/")
if r.status != 200: sys.exit(f"refused by GlitchTip: {r.status} {r.geturl()} {me[:200]}")
me = json.loads(me); jar.save(ignore_discard=True, ignore_expires=True)
r, team = get(W + "api/0/organizations/team/members/")
print("signed in", me["email"], *[m["role"] for m in json.loads(team) if m["email"] == me["email"]] if r.status == 200 else ["no organization:", r.status])
P
person() { python3 "$tmp/person.py" "$tmp/ca.crt" "$@" 2>&1; }
sees() { local out want; out="$(person "${@:2}")" || true; echo "$out" | sed 's/^/  /'; while read -r want; do case "$out" in *"$want"*) ;; *) fail "expected: $want" ;; esac; done <<<"$1"; }

own() { curl -s -o "$tmp/r" -w '%{http_code}' --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 "$@"; }
w=https://errors.example.com; api=$w/api/0
# does <status> <who> <curl arguments>: a call with the session of that person, as the page makes it
does() { local want="$1" who="$2" code; shift 2; code="$(own -b "$tmp/$who.jar" -e "$w/" -H "X-CSRFToken: $(awk '$6=="csrftoken"{print $7}' "$tmp/$who.jar")" -H 'Content-Type: application/json' "$@")"; [ "$code" = "$want" ] || fail "$who: $code instead of $want for ${*: -1}: $(cut -c1-300 "$tmp/r")"; }

for u in organizations/ organizations/team/members/ organizations/team/issues/; do code="$(own $api/$u)"; [ "$code" = 401 ] || fail "a stranger reads $u: $code"; done
code="$(own $w/api/settings/)"; jq -e '.socialApps | map(.provider) == ["keycloak"]' "$tmp/r" >/dev/null || fail "no Keycloak on the sign-in page: $code $(cut -c1-300 "$tmp/r")"
jq -e '.enableUserRegistration == false' "$tmp/r" >/dev/null || fail "people can sign up without Keycloak"
own -c "$tmp/none.jar" $w/_allauth/browser/v1/config >/dev/null
does 403 none -d '{"email":"stranger@example.com","password":"A-Stranger-2026"}' $w/_allauth/browser/v1/auth/signup
echo "nothing without a sign-in: ok"

kc() { curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -H "Authorization: Bearer ${t:-}" -H 'Content-Type: application/json' "$@"; }
admin="$(kubectl get secret $r-keycloak -o jsonpath='{.data.admin-password}' | base64 -d)"
token() { t="$(curl -fsS --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 -d client_id=admin-cli -d grant_type=password -d username=admin --data-urlencode "password=$admin" https://login.example.com/realms/master/protocol/openid-connect/token | jq -r .access_token)"; }
realm=https://login.example.com/admin/realms/errors
first="$(kubectl get secret error-tracking-stack -o jsonpath='{.data.first-password}' | base64 -d)"
token
kc $realm/users -d '{"username":"sam","email":"sam@example.com","emailVerified":true,"enabled":true,"firstName":"Sam","lastName":"Operator","credentials":[{"type":"password","value":"Errors-Work-2026","temporary":false}]}'
sam="$(kc "$realm/users?username=sam&exact=true" | jq -r '.[0].id')"
# the second person comes first: the owner is made before anybody can sign in
sees "signed in sam@example.com member" sam sam Errors-Work-2026 -
sees "refused" first first@example.com wrong-password -
sees "$(printf 'new password asked\nsigned in first@example.com owner')" first first@example.com "$first" New-Errors-2026
echo "sign-in: ok"

does 201 first -d '{"slug":"web"}' $api/organizations/team/teams/
does 201 first -d '{"name":"shop","platform":"python"}' $api/teams/team/web/projects/
does 200 first $api/projects/team/shop/keys/; dsn="$(jq -r '.[0].dsn.public' "$tmp/r")"
case "$dsn" in https://*@errors.example.com/*) ;; *) fail "the DSN: $dsn" ;; esac
# the Sentry SDK in the image of GlitchTip, in a Pod of its own, over the public address
sdk="$(kubectl get deployment/$r-glitchtip -o jsonpath='{.spec.template.spec.containers[0].image}')"
send() { kubectl run "$1" --image="$sdk" --restart=Never --overrides='{"spec":{"volumes":[{"name":"ca","configMap":{"name":"company-ca"}}],"containers":[{"name":"'"$1"'","image":"'"$sdk"'","volumeMounts":[{"name":"ca","mountPath":"/ca"}],"command":["python","-c","import sys, sentry_sdk\nsentry_sdk.init(sys.argv[1], ca_certs=\"/ca/ca.crt\", debug=True)\ntry: 1 / 0\nexcept ZeroDivisionError as e: print(\"sent\", sentry_sdk.capture_exception(e))\nsentry_sdk.flush(20)","'"$2"'"]}]}}' >/dev/null
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$1" --timeout=180s >/dev/null || fail "the app: $(kubectl logs "$1" | tail -20)"; }
issues() { does 200 "$1" $api/projects/team/shop/issues/; jq "[.[] | select(.title | contains(\"ZeroDivisionError\"))] | length" "$tmp/r"; }
key="${dsn#https://}"; key="${key%%@*}"
send stranger "${dsn/$key/00000000000000000000000000000000}"
kubectl logs stranger | grep -E '40[0-9]' >/dev/null || fail "a wrong key was not refused: $(kubectl logs stranger | tail -20)"
[ "$(issues first)" = 0 ] || fail "an error came in with a wrong key"
send shop "$dsn"
n=0; until [ "$(issues first)" = 1 ]; do n=$((n+1)); [ $n -lt 40 ] || fail "the error never became an issue: $(kubectl logs shop | tail -20)"; sleep 3; done
echo "an error from a Sentry SDK: ok"

[ "$(issues sam)" = 1 ] || fail "Sam does not see the issue"
does 403 sam -d '{"slug":"other"}' $api/organizations/team/teams/
does 403 sam -d '{"name":"other"}' $api/teams/team/web/projects/
does 200 sam $api/organizations/team/members/; me="$(jq -r '.[] | select(.email == "sam@example.com") | .id' "$tmp/r")"
does 403 sam -X PUT -d '{"orgRole":"owner","teamRoles":[]}' "$api/organizations/team/members/$me/"
does 200 first -X PUT -d '{"orgRole":"admin","teamRoles":[]}' "$api/organizations/team/members/$me/"
echo "a second person: ok"

restarted() { kubectl rollout status deployment/$r-keycloak --timeout=900s >/dev/null; kubectl rollout status deployment/$r-glitchtip --timeout=900s >/dev/null; answers; }
kubectl delete pod -l "app.kubernetes.io/instance=$r" --wait >/dev/null
restarted
sees "signed in sam@example.com admin" sam sam Errors-Work-2026 -
[ "$(issues sam)" = 1 ] || fail "the issue is gone after a restart"
echo "restart: ok"
helm upgrade $r "$chart" "${flags[@]}" --set glitchtip.podAnnotations.gate=upgrade --wait --timeout 20m >/dev/null || fail "the upgrade failed"
restarted
[ "$(kubectl get secret error-tracking-stack -o jsonpath='{.data.first-password}' | base64 -d)" = "$first" ] || fail "the generated password changed on upgrade"
sees "signed in first@example.com owner" first first@example.com New-Errors-2026 -
does 200 first $api/organizations/team/members/; [ "$(jq -c 'map(.email + " " + .role) | sort' "$tmp/r")" = '["first@example.com owner","sam@example.com admin"]' ] || fail "the people: $(cat "$tmp/r")"
[ "$(issues first)" = 1 ] || fail "the issue is gone after the upgrade"
echo "upgrade: ok"

# Keycloak is away: GlitchTip starts all the same, and the password from its Secret works
kubectl scale deployment/$r-keycloak --replicas=0 >/dev/null
kubectl rollout restart deployment/$r-glitchtip >/dev/null; kubectl rollout status deployment/$r-glitchtip --timeout=900s >/dev/null || fail "GlitchTip does not start without Keycloak"
curl -fsS -m 10 -o /dev/null --retry 30 --retry-delay 2 --retry-all-errors --cacert "$tmp/ca.crt" --connect-to ::127.0.0.1:18443 $w/_health/ 2>/dev/null || fail "no answer without Keycloak"
pw="$(kubectl get secret $r-glitchtip -o jsonpath='{.data.owner-password}' | base64 -d)"
does 400 none -d '{"email":"first@example.com","password":"wrong-password"}' $w/_allauth/browser/v1/auth/login
does 200 none -d "{\"email\":\"first@example.com\",\"password\":\"$pw\"}" $w/_allauth/browser/v1/auth/login
kubectl scale deployment/$r-keycloak --replicas=1 >/dev/null; restarted
echo "without Keycloak: ok"

# somebody who leaves: off in Keycloak, then removed in GlitchTip
sees "signed in sam@example.com admin" sam sam Errors-Work-2026 -
token
kc -X PUT "$realm/users/$sam" -d '{"enabled":false}'
sees "refused" new sam Errors-Work-2026 -
[ "$(issues sam)" = 1 ] || fail "the README says that an open session lives on"
does 204 first -X DELETE "$api/organizations/team/members/$me/"
does 404 sam $api/organizations/team/issues/
does 404 sam $api/projects/team/shop/issues/
echo "somebody who leaves: ok"
echo "error-tracking-stack gate passed"
