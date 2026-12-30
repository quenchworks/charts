#!/usr/bin/env bash
# InvoiceShelf gate, on the current kind cluster. Usage: gate-invoiceshelf.sh [chart folder]. Passes when:
#   - the setup pages are closed from the first answer on, and strangers see no invoice,
#   - the generated password signs the admin in as a browser does, a wrong one does not,
#   - the company has the country, currency and time zone of the values,
#   - invoices and their PDFs survive a restart, an upgrade to an own address with TLS, and an uninstall with a new install.
set -euo pipefail
chart="${1:-quench/invoiceshelf}"; n=rtest-invoiceshelf; tmp="$(mktemp -d)"; pf=""
export W=http://localhost:18081 CA="" T="$tmp"
fail() { echo "::error::$*"; kubectl get pods -o wide; kubectl logs "deployment/$n" --tail 40 || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
admin_pw() { kubectl get secret "$n" -o jsonpath='{.data.admin-password}' | base64 -d; }
bill() { # bill <round>: one more invoice, and every earlier one is still there
  stop; kubectl rollout status "deployment/$n" --timeout=300s >/dev/null
  kubectl port-forward "svc/$n" 18081:8080 >/dev/null 2>&1 & pf=$!
  curl -fsSk -o /dev/null --retry 60 --retry-delay 1 --retry-all-errors --resolve "$n:18081:127.0.0.1" "$W/up" 2>/dev/null || fail "no answer ($1)"
  PW="$(admin_pw)" python3 "$tmp/bill.py" "$1" || fail "$1"
}
install() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --set appURL="$W" --wait --timeout 8m >/dev/null || fail "install"; }
cat > "$tmp/bill.py" <<'PY'
import http.cookiejar, json, os, socket, ssl, sys, urllib.error, urllib.parse, urllib.request
W, T, MAIL = os.environ["W"], os.environ["T"], "gate@quench-works.com"
STATE = os.path.join(T, "state.json")
real = socket.getaddrinfo
socket.getaddrinfo = lambda h, *a, **k: real("127.0.0.1" if h == "rtest-invoiceshelf" else h, *a, **k)

class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k): return None

class Browser:
    def __init__(self):
        self.jar = http.cookiejar.CookieJar()
        tls = ssl.create_default_context(cafile=os.environ["CA"] or None)
        self.o = urllib.request.build_opener(Stay, urllib.request.HTTPCookieProcessor(self.jar), urllib.request.HTTPSHandler(context=tls))
        self.call("GET", "/login")
    def call(self, method, path, body=None):
        h = {"Accept": "application/json", "Content-Type": "application/json", "company": "1", "Referer": W + "/", "Origin": W}
        h.update({"X-XSRF-TOKEN": urllib.parse.unquote(c.value) for c in self.jar if c.name == "XSRF-TOKEN"})
        try: r = self.o.open(urllib.request.Request(W + path, json.dumps(body).encode() if body is not None else None, h, method=method), timeout=60)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.headers.get("Location", ""), r.read()
    def ok(self, method, path, body=None):
        c, at, b = self.call(method, path, body)
        assert c in (200, 201), f"{method} {path}: {c} {at} {b[:300]}"
        return b

s = json.load(open(STATE)) if os.path.exists(STATE) else []
stranger = Browser()
for m, p in (("GET", "/installation"), ("GET", "/api/v1/installation/wizard-step"), ("POST", "/api/v1/installation/login"), ("POST", "/api/v1/installation/database/config")):
    c, at, b = stranger.call(m, p, {} if m == "POST" else None)
    assert c == 302 and at.endswith("/login"), f"{m} {p} is open: {c} {at} {b[:200]}"
for p in ["/api/v1/invoices"] + ["/invoices/pdf/" + h for _, h in s]:
    c, at, b = stranger.call("GET", p)
    assert c in (302, 401) and b"%PDF" not in b, f"a stranger reads {p}: {c}"
for mail, pw in ((MAIL, "wrong-password"), ("admin@invoiceshelf.com", "invoiceshelf@123")):
    assert stranger.call("POST", "/login", {"email": mail, "password": pw})[0] == 422, "a wrong password is not refused: " + mail
me = Browser()
c, at, b = me.call("POST", "/login", {"email": MAIL, "password": os.environ["PW"]})
assert c in (200, 204, 302), f"the admin cannot sign in: {c} {b[:300]}"
secure = [k.secure for k in me.jar if k.name.endswith("_session")]
assert secure == [W.startswith("https")], f"the session cookie: secure={secure}"
have = json.loads(me.ok("GET", "/api/v1/company/settings?settings[]=currency&settings[]=time_zone"))
chf = next(x["id"] for x in json.loads(me.ok("GET", "/api/v1/currencies"))["data"] if x["code"] == "CHF")
assert str(have["currency"]) == str(chf) and have["time_zone"] == "Europe/Zurich", f"the company's settings: {have}"
if not s: me.ok("POST", "/api/v1/customers", {"name": "Gate & Co", "currency_id": chf, "enable_portal": False, "billing": {}, "shipping": {}})
who = json.loads(me.ok("GET", "/api/v1/customers"))["data"][0]["id"]
no = f"GATE-{len(s) + 1}"
item = {"name": "Work", "quantity": 2, "price": 45050, "discount_type": "fixed", "discount": 0, "discount_val": 0, "tax": 0, "total": 90100, "taxes": []}
i = json.loads(me.ok("POST", "/api/v1/invoices", {"invoice_date": "2026-12-30", "customer_id": who, "currency_id": chf, "invoice_number": no, "exchange_rate": 1, "discount": 0, "discount_type": "fixed",
    "discount_val": 0, "sub_total": 90100, "total": 90100, "tax": 0, "template_name": "invoice1", "items": [item], "taxes": []}))["data"]
assert i["total"] == 90100, i
s.append([no, i["unique_hash"]])
numbers = {x["invoice_number"] for x in json.loads(me.ok("GET", "/api/v1/invoices?limit=50"))["data"]}
assert numbers == {k for k, _ in s}, f"invoices: {numbers}, expected {s}"
for no, h in s:
    b = me.ok("GET", "/invoices/pdf/" + h)
    assert b.startswith(b"%PDF-") and len(b) > 5000, f"the PDF of {no}: {b[:100]}"
json.dump(s, open(STATE, "w"))
print(f"{sys.argv[1]}: {len(s)} invoices with their PDFs")
PY

install
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(admin_pw)"; [ "${#pw}" -ge 24 ] || fail "no generated password"
bill "first start"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
bill "restart"
W="https://$n:18081"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set appURL="$W" --wait --timeout 8m >/dev/null || fail "upgrade"
kubectl get secret "$n-tls" -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"; CA="$tmp/ca.crt"
[ "$(admin_pw)" = "$pw" ] || fail "the upgrade made another password"
bill "own address with TLS"
if curl -fsS -o /dev/null http://localhost:18081/up 2>/dev/null; then fail "plain HTTP still answers with tls.enabled"; fi
stop; helm uninstall rtest --wait >/dev/null
W=http://localhost:18081; CA=""
install
[ "$(admin_pw)" = "$pw" ] || fail "the new install made another password"
bill "uninstall and new install"
echo "invoiceshelf gate passed"
