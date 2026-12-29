#!/usr/bin/env bash
# Libredesk gate, on the current kind cluster. Usage: gate-libredesk.sh [chart folder]. Passes when:
#   - the generated admin password signs in and a wrong one does not,
#   - a visitor's chat with a picture reaches the agent, and the agent's answer reaches the visitor,
#   - a restart, a deleted Valkey pod, an upgrade, and an uninstall with a new install keep the chat, the picture, the password and
#     the encryption key.
set -euo pipefail
chart="${1:-quench/libredesk}"; n=rtest-libredesk; pf=""
fail() { echo "::error::$*"; kubectl get pods -o wide; kubectl logs "deployment/$n" --tail 30 || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap stop EXIT
secret() { kubectl get secret "$n" -o jsonpath="{.data.$1}" | base64 -d; }
chat() { # chat first|again: one round of the checks below
  stop; kubectl rollout status "deployment/$n" --timeout=300s >/dev/null
  kubectl port-forward "svc/$n" 19000:9000 >/dev/null 2>&1 & pf=$!
  curl -fsS -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors http://localhost:19000/health 2>/dev/null || fail "no answer on /health"
  PW="$(secret admin-password)" python3 "$W/chat.py" "$1" || fail "chat ($1)"
}
W="$(mktemp -d)"
cat > "$W/chat.py" <<'PY'
import base64, hashlib, hmac, json, os, sys, time, urllib.request, urllib.error
BASE, STATE = "http://localhost:19000", os.path.join(os.path.dirname(__file__), "state.json")
KEY = "quench-gate-customer-secret-0001"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

def call(method, path, hdr, body=None, ctype="application/json"):
    data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data, {"Content-Type": ctype, **hdr}, method=method)
    try:
        r = urllib.request.urlopen(req, timeout=30)
    except urllib.error.HTTPError as e:
        r = e
    return r.status, r.read(), r.headers

def ok(method, path, hdr, body=None, **kw):
    c, b, _ = call(method, path, hdr, body, **kw)
    assert c == 200, f"{method} {path}: {c} {b[:300]}"
    return json.loads(b)["data"]

assert call("POST", "/api/v1/auth/login", {}, {"email": "System", "password": "Wrong-Password-1"})[0] != 200, "a wrong password signs in"
c, b, h = call("POST", "/api/v1/auth/login", {}, {"email": "System", "password": os.environ["PW"]})
assert c == 200, f"the generated password does not sign in: {c} {b[:300]}"
jar = dict(x.split(";")[0].split("=", 1) for x in h.get_all("Set-Cookie"))
agent = {"Cookie": "; ".join(f"{k}={v}" for k, v in jar.items()), "X-CSRFTOKEN": jar["csrf_token"]}
assert call("GET", "/api/v1/inboxes", {})[0] != 200, "inboxes are open without a session"

if sys.argv[1] == "first":
    look = {"colors": {"primary": "#112233"}, "launcher": {"color": "#112233"},
            "home_screen": {"header_text_color": "black", "background": {"type": "solid", "color": "#ffffff"}}}
    start = {"allow_start_conversation": True}
    inbox = ok("POST", "/api/v1/inboxes", agent, {"name": "Shop", "channel": "livechat", "enabled": True, "from": "Shop <shop@example.com>", "secret": KEY,
        "config": {"brand_name": "Shop", "theme": "light", "branding": {"light": look, "dark": look}, "session_duration": "24h",
                   "launcher": {"position": "right", "spacing": {"side": 20, "bottom": 20}}, "features": {"file_upload": True}, "visitors": start, "users": start}})["uuid"]
    visitor = {"X-Libredesk-Inbox-ID": inbox, "X-Real-IP": "203.0.113.7"}
    chat = ok("POST", "/api/v1/widget/chat/conversations/init", visitor, {"message": "Where is order quench-42?"})
    s = {"inbox": inbox, "chat": chat["conversation"]["uuid"], "token": chat["session_token"], "round": 0}
else:
    s = json.load(open(STATE))
s["round"] += 1
visitor = {"X-Libredesk-Inbox-ID": s["inbox"], "Authorization": "Bearer " + s["token"]}
messages = f"/api/v1/conversations/{s['chat']}/messages"

if s["round"] == 1:
    form = b"".join([b'--q\r\nContent-Disposition: form-data; name="conversation_uuid"\r\n\r\n', s["chat"].encode(),
        b'\r\n--q\r\nContent-Disposition: form-data; name="files"; filename="box.png"\r\nContent-Type: image/png\r\n\r\n', PNG, b"\r\n--q--\r\n"])
    ok("POST", "/api/v1/widget/media/upload", visitor, form, ctype="multipart/form-data; boundary=q")
seen = json.dumps(ok("GET", messages, agent))
assert "quench-42" in seen, "the agent does not see the visitor's message: " + seen[:400]
def pictures(x):
    if isinstance(x, dict):
        if str(x.get("url", "")) and x.get("content_type") == "image/png": yield x["url"]
        for v in x.values(): yield from pictures(v)
    elif isinstance(x, list):
        for v in x: yield from pictures(v)
urls = list(pictures(ok("GET", messages, agent)))
assert urls, "the agent does not see the picture: " + seen[:600]
path = "/" + urls[0].split("://", 1)[-1].split("/", 1)[-1]
c, b, _ = call("GET", path, agent)
assert c == 200 and b[:4] == b"\x89PNG", f"the picture is gone: {c} {path}"

ok("POST", messages, agent, {"message": f"Answer {s['round']}", "sender_type": "agent"})
for _ in range(30):
    got = json.dumps(ok("GET", "/api/v1/widget/chat/conversations/" + s["chat"], visitor))
    if all(f"Answer {i}" in got for i in range(1, s["round"] + 1)): break
    time.sleep(1)
else:
    raise SystemExit("the visitor misses an answer: " + got[:600])

# a signed-in customer: the server needs its encryption key to read the inbox's secret
b64 = lambda x: base64.urlsafe_b64encode(x).rstrip(b"=")
now = int(time.time())
part = b64(b'{"alg":"HS256","typ":"JWT"}') + b"." + b64(json.dumps({"external_user_id": "42", "email": "ada@example.com", "first_name": "Ada", "iat": now, "exp": now + 600}).encode())
def exchange(key):
    jwt = part + b"." + b64(hmac.new(key.encode(), part, hashlib.sha256).digest())
    return call("POST", "/api/v1/widget/chat/auth/exchange", {"X-Libredesk-Inbox-ID": s["inbox"]}, {"jwt": jwt.decode()})
c, b, _ = exchange(KEY)
assert c == 200, f"a signed customer is refused: {c} {b[:300]}"
assert exchange("not-the-secret")[0] == 401, "a wrongly signed customer gets in"
json.dump(s, open(STATE, "w"))
print(f"round {s['round']}: agent and visitor see each other's messages and the picture")
PY

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null
key="$(secret encryption-key)"; pw="$(secret admin-password)"
[ "${#key}" = 32 ] || fail "the encryption key has ${#key} characters"
chat first

kubectl delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=libredesk" --wait=true >/dev/null
chat again
kubectl delete pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=valkey" --wait=true >/dev/null
kubectl wait --for=condition=Ready pod -l "app.kubernetes.io/instance=rtest,app.kubernetes.io/name=valkey" --timeout=180s >/dev/null
chat again
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set podAnnotations.gate=upgrade --wait --timeout 8m >/dev/null
[ "$(secret encryption-key)" = "$key" ] || fail "the upgrade made another encryption key"
[ "$(secret admin-password)" = "$pw" ] || fail "the upgrade made another admin password"
chat again
stop; helm uninstall rtest --wait >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null
[ "$(secret encryption-key)" = "$key" ] || fail "the new install made another encryption key"
chat again
echo "libredesk: sign-in, a chat with a picture in both directions, signed customers; all kept over a restart, a lost Valkey pod, an upgrade and a new install: ok"
