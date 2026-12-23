# Gives listmonk a mailbox on Stalwart to send from. Every step looks first, so a second run changes nothing.
import base64, http.cookiejar, json, os, smtplib, ssl, sys, time, urllib.parse, urllib.request, uuid

E = os.environ
DOMAIN, MAILBOX, PASSWORD = E["MAIL_DOMAIN"], E["MAIL_MAILBOX"], E["MAIL_PASSWORD"]
ADDRESS = f"{MAILBOX}@{DOMAIN}"
STALWART, LISTMONK, SMTP_HOST = E["STALWART_URL"], E["LISTMONK_URL"], E["SMTP_HOST"]


def wait(url):
    for _ in range(120):
        try:
            return urllib.request.urlopen(url, timeout=5).read()
        except OSError:
            time.sleep(5)
    sys.exit(f"{url} does not answer")


# Stalwart: the domain and the mailbox
wait(STALWART + "/healthz/live")
auth = {"Authorization": "Basic " + base64.b64encode(("admin:" + E["STALWART_PASSWORD"]).encode()).decode(),
        "Content-Type": "application/json"}


def stalwart(path, body=None):
    data = json.dumps(body).encode() if body else None
    return json.load(urllib.request.urlopen(urllib.request.Request(STALWART + path, data, auth), timeout=30))


account = stalwart("/jmap/session")["primaryAccounts"]["urn:stalwart:jmap"]


def jmap(method, **args):
    body = {"using": ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"],
            "methodCalls": [[method, {"accountId": account, **args}, "0"]]}
    return stalwart("/jmap/", body)["methodResponses"][0][1]


def ensure(kind, match, new):
    for item in jmap(f"x:{kind}/get", ids=None)["list"]:
        if match(item):
            print(f"Stalwart: {kind.lower()} {new['name']} is there")
            return item["id"]
    reply = jmap(f"x:{kind}/set", create={"new": new})
    if "new" not in (reply.get("created") or {}):
        sys.exit(f"Stalwart refuses the {kind.lower()} {new['name']}: {json.dumps(reply)}")
    print(f"Stalwart: {kind.lower()} {new['name']} created")
    return reply["created"]["new"]["id"]


domain = ensure("Domain", lambda d: d["name"] == DOMAIN, {"name": DOMAIN})
ensure("Account", lambda a: a.get("name") == MAILBOX and a.get("domainId") == domain,
       {"@type": "User", "name": MAILBOX, "domainId": domain,
        "credentials": {"0": {"@type": "Password", "secret": PASSWORD}}})

# Stalwart makes its own certificate until it gets a real one, so there is nothing to verify it against
with smtplib.SMTP_SSL(SMTP_HOST, 465, timeout=30, context=ssl._create_unverified_context()) as smtp:
    try:
        smtp.login(ADDRESS, PASSWORD)
    except smtplib.SMTPAuthenticationError:
        sys.exit(f"Stalwart refuses the password in the Secret for {ADDRESS}: set the same one in both places")

# listmonk: send through that mailbox, unless its mail server was already changed from the example
browser = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


def listmonk(path, body=None, method=None, form=False):
    data = None if body is None else (urllib.parse.urlencode(body) if form else json.dumps(body)).encode()
    kind = "application/x-www-form-urlencoded" if form else "application/json"
    request = urllib.request.Request(LISTMONK + path, data, {"Content-Type": kind}, method=method)
    return browser.open(request, timeout=30).read()


wait(LISTMONK + "/health")
listmonk("/admin/login", {"username": E["LISTMONK_USER"], "password": E["LISTMONK_PASSWORD"]}, form=True)
if json.loads(listmonk("/api/settings"))["data"]["smtp"][0]["host"] != "smtp.yoursite.com":
    print("listmonk: a mail server is set, left as it is")
    sys.exit()
settings = {"app.from_email": f"{E['MAIL_NAME']} <{ADDRESS}>"}
if E["ROOT_URL"]:
    settings["app.root_url"] = E["ROOT_URL"]
# the mail server goes last: it marks the setup as done
settings["smtp"] = [{
    "name": "", "uuid": str(uuid.uuid4()), "enabled": True, "host": SMTP_HOST, "port": 465, "auth_protocol": "plain",
    "username": ADDRESS, "password": PASSWORD, "hello_hostname": "", "tls_type": "TLS", "tls_skip_verify": True,
    "max_conns": 5, "idle_timeout": "15s", "wait_timeout": "5s", "max_msg_retries": 2, "msg_retry_delay": "1s",
    "email_headers": [], "from_addresses": []}]
for key, value in settings.items():
    listmonk("/api/settings/" + key, value, method="PUT")
    time.sleep(3)  # listmonk restarts itself half a second after every change
    wait(LISTMONK + "/health")
print(f"listmonk: sends as {ADDRESS} through {SMTP_HOST}")
