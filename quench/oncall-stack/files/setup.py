# Makes a service in GoAlert for the alerts from Prometheus and gives Alertmanager its addresses.
# Every step looks first, so a second run changes nothing.
import base64, http.client, json, os, ssl, sys, time, urllib.parse, urllib.request

E = os.environ
GOALERT, SERVICE = E["GOALERT_URL"], E["SERVICE_NAME"]

for _ in range(120):
    try:
        urllib.request.urlopen(GOALERT + "/health", timeout=5)
        break
    except OSError:
        time.sleep(5)
else:
    sys.exit("GoAlert does not answer")

# Sign in by hand: with an https public address the session cookie is marked secure, and this request is plain HTTP.
host = urllib.parse.urlsplit(GOALERT)
conn = http.client.HTTPConnection(host.hostname, host.port, timeout=30)
conn.request("POST", "/api/v2/identity/providers/basic",
             urllib.parse.urlencode({"username": E["GOALERT_USER"], "password": E["GOALERT_PASSWORD"]}),
             {"Content-Type": "application/x-www-form-urlencoded", "Referer": E["PUBLIC_URL"].rstrip("/") + "/"})
reply = conn.getresponse()
cookies = [c.split(";")[0] for c in reply.headers.get_all("Set-Cookie") or [] if c.startswith("goalert_session")]
if not any(c.split("=", 1)[1] for c in cookies):
    sys.exit(f"GoAlert refuses the login of {E['GOALERT_USER']} ({reply.status})")


def graphql(query, **variables):
    request = urllib.request.Request(GOALERT + "/api/graphql", json.dumps({"query": query, "variables": variables}).encode(),
                                     {"Content-Type": "application/json", "Cookie": "; ".join(cookies)})
    out = json.load(urllib.request.urlopen(request, timeout=30))
    if out.get("errors"):
        sys.exit(f"GoAlert: {json.dumps(out['errors'])}")
    return out["data"]


FIELDS = "id name integrationKeys { id name type } heartbeatMonitors { id name }"
found = graphql("query($s: String!) { services(input: {search: $s, first: 100}) { nodes { %s } } }" % FIELDS, s=SERVICE)
service = next((s for s in found["services"]["nodes"] if s["name"] == SERVICE), None)
if service:
    print(f"GoAlert: service {SERVICE} is there")
else:
    me = graphql("{ user { id } }")["user"]["id"]
    service = graphql("mutation($i: CreateServiceInput!) { createService(input: $i) { %s } }" % FIELDS, i={
        "name": SERVICE, "description": "Alerts from Prometheus",
        "newEscalationPolicy": {"name": SERVICE, "steps": [{
            "delayMinutes": int(E["ESCALATE_AFTER"]),
            "actions": [{"type": "builtin-user", "args": {"user_id": me}}]}]}})["createService"]
    print(f"GoAlert: service {SERVICE} made, {E['GOALERT_USER']} is on call")

key = next((k for k in service["integrationKeys"] if k["type"] == "prometheusAlertmanager"), None) or graphql(
    "mutation($i: CreateIntegrationKeyInput!) { createIntegrationKey(input: $i) { id } }",
    i={"serviceID": service["id"], "type": "prometheusAlertmanager", "name": "Alertmanager"})["createIntegrationKey"]
beat = next((h for h in service["heartbeatMonitors"] if h["name"] == "Prometheus"), None) or graphql(
    "mutation($i: CreateHeartbeatMonitorInput!) { createHeartbeatMonitor(input: $i) { id } }",
    i={"serviceID": service["id"], "name": "Prometheus", "timeoutMinutes": int(E["SILENT_AFTER"]),
       "additionalDetails": "Prometheus or Alertmanager is down, or cannot reach GoAlert."})["createHeartbeatMonitor"]

if E.get("NTFY_URL"):
    config = {c["id"]: c["value"] for c in graphql("{ config(all: true) { id value } }")["config"]}
    if config["Webhook.Enable"] != "true":
        graphql("mutation($i: [ConfigValueInput!]) { setConfig(input: $i) }",
                i=[{"id": "Webhook.Enable", "value": "true"}, {"id": "Webhook.AllowedURLs", "value": E["NTFY_URL"]}])
        print("GoAlert: webhooks on, only to ntfy")

# Kubernetes: the Secret that Alertmanager reads
account = "/var/run/secrets/kubernetes.io/serviceaccount/"
encode = lambda s: base64.b64encode(s.encode()).decode()
request = urllib.request.Request(
    f"https://kubernetes.default.svc/api/v1/namespaces/{E['NAMESPACE']}/secrets/{E['URLS_SECRET']}",
    json.dumps({"data": {"alerts-url": encode(f"{GOALERT}/api/v2/prometheusalertmanager/incoming?token={key['id']}"),
                         "heartbeat-url": encode(f"{GOALERT}/api/v2/heartbeat/{beat['id']}")}}).encode(),
    {"Content-Type": "application/merge-patch+json", "Authorization": "Bearer " + open(account + "token").read()},
    method="PATCH")
urllib.request.urlopen(request, timeout=30, context=ssl.create_default_context(cafile=account + "ca.crt")).read()
print("Alertmanager: has its addresses in GoAlert")
