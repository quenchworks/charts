#!/usr/bin/env bash
# Apache Answer gate, on the current kind cluster. Usage: gate-answer.sh [chart folder]. Passes when:
#   - the generated admin password signs in, a wrong one does not, and the installer is never served,
#   - a visitor without an account reads every question with its picture and answer,
#   - a restart, a restart without the database, a changed database password, an upgrade, and an uninstall with a new install keep
#     the questions, the picture, the answers and the password.
set -euo pipefail
chart="${1:-quench/answer}"; n=rtest-answer; pf=""
fail() { echo "::error::$*"; kubectl get pods -o wide; kubectl logs "deployment/$n" --all-containers --tail 30 || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap stop EXIT
admin_pw() { kubectl get secret "$n" -o jsonpath='{.data.admin-password}' | base64 -d; }
qa() { # qa first|again: one round of the checks below
  stop; kubectl rollout status "deployment/$n" --timeout=300s >/dev/null
  kubectl port-forward "svc/$n" 18480:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors http://localhost:18480/healthz 2>/dev/null || fail "no answer on /healthz"
  PW="$(admin_pw)" python3 "$W/qa.py" "$1" || fail "questions and answers ($1)"
}
install() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null || fail "install"; }
W="$(mktemp -d)"
cat > "$W/qa.py" <<'PY'
import base64, json, os, sys, urllib.request, urllib.error
BASE, STATE = "http://localhost:18480", os.path.join(os.path.dirname(__file__), "state.json")
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

def call(method, path, token="", body=None, ctype="application/json"):
    data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data, {"Content-Type": ctype, **({"Authorization": token} if token else {})}, method=method)
    try:
        r = urllib.request.urlopen(req, timeout=30)
    except urllib.error.HTTPError as e:
        r = e
    return r.status, r.read()

def ok(method, path, token="", body=None, **kw):
    c, b = call(method, "/answer/api/v1" + path, token, body, **kw)
    assert c == 200, f"{method} {path}: {c} {b[:300]}"
    return json.loads(b)["data"]

mail = "admin@example.com"
assert call("POST", "/answer/api/v1/user/login/email", "", {"e_mail": mail, "pass": "wrong-password"})[0] != 200, "a wrong password signs in"
# an unknown address gets the web app's page; the installer would answer with JSON
c, b = call("POST", "/installation/base-info", "", {})
assert b.lstrip().startswith(b"<"), f"the installer answers: {c} {b[:200]}"
c, b = call("GET", "/swagger/index.html")
assert b"swagger-ui" not in b, "the API documentation is on"
token = ok("POST", "/user/login/email", "", {"e_mail": mail, "pass": os.environ["PW"]})["access_token"]

s = json.load(open(STATE)) if sys.argv[1] == "again" else {"asked": [], "picture": ""}
if not s["picture"]:
    form = b'--q\r\nContent-Disposition: form-data; name="source"\r\n\r\npost\r\n--q\r\nContent-Disposition: form-data; name="file"; filename="kiln.png"\r\nContent-Type: image/png\r\n\r\n' + PNG + b"\r\n--q--\r\n"
    s["picture"] = ok("POST", "/file", token, form, ctype="multipart/form-data; boundary=q")
    assert s["picture"].startswith("http://localhost:8080/uploads/"), "the picture's address does not start with site.url: " + s["picture"]
word = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel"][len(s["asked"])]
q = ok("POST", "/question", token, {"title": f"Why is kiln {word} cold today?", "content": f"It reads **quench-{word}**. ![kiln]({s['picture']})",
    "tags": [{"slug_name": "kiln", "display_name": "kiln", "original_text": "", "parsed_text": ""}]})["id"]
ok("POST", "/answer", token, {"question_id": q, "content": f"Look at burner {word}, it may be off."})
s["asked"].append([q, word])
for q, word in s["asked"]:
    c, page = call("GET", "/questions/" + q)
    page = page.decode()
    assert c == 200 and f"<strong>quench-{word}</strong>" in page and f"burner {word}" in page, f"a visitor misses question {word} or its answer: {c} {page[:400]}"
c, b = call("GET", s["picture"].removeprefix("http://localhost:8080"))
assert c == 200 and b[:4] == b"\x89PNG", f"the picture is gone: {c}"
json.dump(s, open(STATE, "w"))
print(f"round {len(s['asked'])}: a visitor reads every question with its answer and picture")
PY

install
pw="$(admin_pw)"; [ "${#pw}" = 24 ] || fail "the password has ${#pw} characters"
qa first

kubectl delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=answer" --wait=true >/dev/null
qa again

# The database is away while the Pod starts: it must wait, not open the installer.
db="$(kubectl get statefulset -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=postgresql" -o name)"
kubectl scale "$db" --replicas=0 >/dev/null
kubectl wait --for=delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=postgresql" --timeout=120s >/dev/null 2>&1 || true
kubectl delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=answer" --wait=true >/dev/null
sleep 20
[ -z "$(kubectl get endpoints "$n" -o jsonpath='{.subsets[*].addresses}' 2>/dev/null)" ] || fail "the Pod takes traffic without its database"
kubectl scale "$db" --replicas=1 >/dev/null
kubectl rollout status "$db" --timeout=180s >/dev/null
qa again

helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set podAnnotations.gate=upgrade --wait --timeout 8m >/dev/null || fail "upgrade"
[ "$(admin_pw)" = "$pw" ] || fail "the upgrade made another admin password"
qa again

# A database password with a quote, a backslash and a space reaches the config file.
new="q'u\\o te-1"
user="$(kubectl exec "$db" -- printenv POSTGRES_USER 2>/dev/null || true)"; user="${user:-answerdb}"
old="$(kubectl get secret rtest-postgresql -o jsonpath='{.data.postgres-password}' | base64 -d)"
printf "ALTER USER \"%s\" PASSWORD '%s';\n" "$user" "${new//\'/\'\'}" | kubectl exec -i "$db" -- env PGPASSWORD="$old" psql -h 127.0.0.1 -U "$user" -d answer -v ON_ERROR_STOP=1 >/dev/null || fail "cannot change the database password"
kubectl patch secret rtest-postgresql --type merge -p "$(NEW="$new" python3 -c 'import base64,json,os; print(json.dumps({"data":{"postgres-password": base64.b64encode(os.environ["NEW"].encode()).decode()}}))')" >/dev/null
kubectl delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=answer" --wait=true >/dev/null
qa again

stop; helm uninstall rtest --wait >/dev/null
install
[ "$(admin_pw)" = "$pw" ] || fail "the new install made another admin password"
qa again
echo "answer: first admin, questions with a picture and answers for visitors; all kept over restarts, a lost database Pod, a changed database password, an upgrade and a new install: ok"
