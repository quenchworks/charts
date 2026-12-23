#!/usr/bin/env bash
# newsletter-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build, and the setup Job finishes,
#   - a campaign made in listmonk arrives in a mailbox on Stalwart, signed, from the right address, with working links,
#   - Stalwart relays nothing without a login and takes no other sender from the newsletter mailbox,
#   - after every pod restarts and the chart is upgraded, the mail is still there, a second campaign arrives,
#     and a mail server changed by hand is left alone.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/newsletter-stack
fail() { echo "::error::$1"; exit 1; }

if [ -z "${SKIP_INSTALL:-}" ]; then
  helm dependency build "$chart" >/dev/null
  helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --wait-for-jobs --timeout 15m
fi
kubectl logs job/rtest-newsletter-setup-1
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

w="$(mktemp -d)"; pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true; rm -r "$w"' EXIT
secret() { kubectl get secret "rtest-$1" -o jsonpath="{.data.$2}" | base64 -d; }
admin_pw="$(secret listmonk admin-password)"
MAIL_PW="$(secret newsletter-mailbox password)"; export MAIL_PW
L=http://127.0.0.1:19000
forward() {
  [ ${#pfs[@]} = 0 ] || kill "${pfs[@]}" 2>/dev/null || true
  pfs=()
  kubectl port-forward svc/rtest-listmonk 19000:9000 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/rtest-stalwart 18080:8080 10025:25 10465:465 10993:993 >/dev/null 2>&1 & pfs+=($!)
  for u in "$L/health" http://127.0.0.1:18080/healthz/live; do
    curl -fsS -o /dev/null --retry 60 --retry-all-errors --retry-delay 2 "$u" 2>/dev/null || fail "$u does not answer"
  done
}
login() { rm -f "$w/jar"; curl -fsS -o /dev/null -c "$w/jar" -d username=admin --data-urlencode "password=$admin_pw" "$L/admin/login"; }
api() { curl -fsS -b "$w/jar" -X "$1" -H 'Content-Type: application/json' "$L/api/$2" "${@:3}"; } # <method> <path> [curl options]

cat > "$w/mail.py" <<'EOF'
import email, imaplib, os, smtplib, ssl, sys, time
ctx = ssl._create_unverified_context()  # Stalwart's own certificate
user, pw = "newsletter@news.test", os.environ["MAIL_PW"]

def read(subject):
    for _ in range(45):
        box = imaplib.IMAP4_SSL("127.0.0.1", 10993, ssl_context=ctx)
        box.login(user, pw)
        box.select("INBOX")
        found = box.search(None, "SUBJECT", f'"{subject}"')[1][0].split()
        if found:
            return email.message_from_bytes(box.fetch(found[0], "(RFC822)")[1][0][1])
        time.sleep(2)
    sys.exit(f"no mail with the subject {subject}")

def refused(name, action, *codes):
    try:
        action()
    except smtplib.SMTPRecipientsRefused as e:
        code = [c for c, _ in e.recipients.values()][0]
    except smtplib.SMTPResponseException as e:
        code = e.smtp_code
    else:
        sys.exit(f"Stalwart allows: {name}")
    if code not in codes:
        sys.exit(f"{name}: refused with {code}, expected {codes}")
    print(f"refused: {name} ({code})")

def submit(login, sender):
    with smtplib.SMTP_SSL("127.0.0.1", 10465, context=ctx, timeout=30) as s:
        if login:
            s.login(user, login)
        s.sendmail(sender, ["someone@example.com"], "Subject: x\r\n\r\nx")

def relay():
    with smtplib.SMTP("127.0.0.1", 10025, timeout=30) as s:
        s.sendmail("a@example.org", ["someone@example.com"], "Subject: x\r\n\r\nx")

if sys.argv[1] == "refusals":
    refused("relay for a stranger", relay, 550)
    refused("send without a login", lambda: submit(None, user), 503)
    refused("log in with a wrong password", lambda: submit("wrong", user), 535)
    refused("send as another address", lambda: submit(pw, "boss@news.test"), 501)
else:
    m = read(sys.argv[2])
    body = "".join(p.get_payload(decode=True).decode() for p in m.walk() if not p.is_multipart())
    for name, ok in {"sender": m["From"] == '"Newsletter" <newsletter@news.test>' or m["From"] == "Newsletter <newsletter@news.test>",
                     "DKIM signature": "d=news.test" in (m["DKIM-Signature"] or ""),
                     "text": "Hello Reader" in body,
                     "unsubscribe link": "http://news.test/subscription/" in body}.items():
        if not ok:
            sys.exit(f"wrong {name}: From {m['From']!r}\n{body[:1500]}")
    print(f"arrived: {sys.argv[2]}")
EOF

campaign() { # <subject>
  local id
  id="$(api POST campaigns -d "$(jq -n --arg s "$1" --argjson l "$list" '{name:$s,subject:$s,lists:[$l],type:"regular",content_type:"html",messenger:"email",body:"<p>Hello {{ .Subscriber.Name }}</p>"}')" | jq -r .data.id)"
  api PUT "campaigns/$id/status" -d '{"status":"running"}' >/dev/null
  python3 "$w/mail.py" read "$1"
}

forward; login
list="$(api POST lists -d '{"name":"gate","type":"public","optin":"single"}' | jq -r .data.id)"
api POST subscribers -d "$(jq -n --argjson l "$list" '{email:"newsletter@news.test",name:"Reader",status:"enabled",lists:[$l],preconfirm_subscriptions:true}')" >/dev/null
campaign "First issue"
python3 "$w/mail.py" refusals

# a mail server changed by hand has to outlive an upgrade
api PUT settings/smtp -d "$(api GET settings | jq --arg p "$MAIL_PW" '.data.smtp | .[0].password = $p | .[0].max_conns = 3')" >/dev/null
before="$MAIL_PW"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --wait-for-jobs --timeout 15m >/dev/null
kubectl logs job/rtest-newsletter-setup-2
[ "$(secret newsletter-mailbox password)" = "$before" ] || fail "the upgrade changed the mailbox password"
forward; login
[ "$(api GET settings | jq '.data.smtp[0].max_conns')" = 3 ] || fail "the upgrade reset the mail server in listmonk"
python3 "$w/mail.py" read "First issue"
campaign "Second issue"
echo "newsletter-stack: a campaign from listmonk arrives through Stalwart, signed, also after a restart and an upgrade; no relay without a login: ok"
