#!/usr/bin/env bash
# oncall-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build, and the setup Job finishes,
#   - an alert from Prometheus opens in GoAlert through Alertmanager and reaches the phone topic in ntfy,
#   - nobody opens an alert without the key, and nobody reads or writes the topic without its login,
#   - after every pod restarts and the chart is upgraded, the alert is still known and closes once its rule is gone,
#   - GoAlert pages when Alertmanager falls silent.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/oncall-stack
fail() { echo "::error::$1"; exit 1; }

if [ -z "${SKIP_INSTALL:-}" ]; then
  helm dependency build "$chart" >/dev/null
  helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m >/dev/null
fi
kubectl logs job/oncall-setup | tail -n 5
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 6 ] || fail "expected six images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

w="$(mktemp -d)"; pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true; rm -r "$w"' EXIT
secret() { kubectl get secret "$1" -o jsonpath="{.data.$2}" | base64 -d; }
admin_pw="$(secret rtest-goalert admin-password)" phone_pw="$(secret oncall-ntfy-login password)"
hook="$(secret oncall-ntfy-login webhook-url)" alerts_url="$(secret oncall-goalert-urls alerts-url)"
G=http://127.0.0.1:18081 N=http://127.0.0.1:18080
forward() {
  [ ${#pfs[@]} = 0 ] || kill "${pfs[@]}" 2>/dev/null || true
  pfs=()
  kubectl port-forward svc/rtest-goalert 18081:8081 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/oncall-ntfy 18080:8080 >/dev/null 2>&1 & pfs+=($!)
  for u in "$G/health" "$N/v1/health"; do
    curl -fsS -o /dev/null --retry 60 --retry-all-errors --retry-delay 2 "$u" 2>/dev/null || fail "$u does not answer"
  done
  curl -sS -o /dev/null -c "$w/jar" -H 'Referer: http://localhost:8081/' --data-urlencode username=admin \
    --data-urlencode "password=$admin_pw" "$G/api/v2/identity/providers/basic"
}
gql() { # <query> [variables]
  local out
  out="$(curl -fsS -b "$w/jar" -H 'Content-Type: application/json' -d "$(jq -n --arg q "$1" --argjson v "${2:-{\}}" '{query:$q,variables:$v}')" "$G/api/graphql")"
  jq -e '.errors | not' <<<"$out" >/dev/null || { echo "GoAlert: $out" >&2; return 1; }
  jq -c .data <<<"$out"
}
phone() { curl -fsS -u "oncall:$phone_pw" "$N/oncall/json?poll=1&since=all"; }
until_ok() { # <seconds> <what> <command...>
  local end=$((SECONDS + $1)) what="$2"; shift 2
  until "$@"; do [ "$SECONDS" -lt "$end" ] || fail "$what"; sleep 5; done
}
code() { curl -sS -o /dev/null -w '%{http_code}' "$@"; }
forward

# the person on call: a contact method with the address from the Secret, and the code that arrives
me="$(gql '{ user { id } }' | jq -r .user.id)"
cm="$(gql 'mutation($i: CreateUserContactMethodInput!) { createUserContactMethod(input: $i) { id } }' \
  "$(jq -n --arg u "$me" --arg h "$hook" '{i:{userID:$u,name:"Phone",dest:{type:"builtin-webhook",args:{webhook_url:$h}},newUserNotificationRule:{delayMinutes:0}}}')" \
  | jq -r .createUserContactMethod.id)"
[ -n "$cm" ] || fail "no contact method"
gql 'mutation($i: SendContactMethodVerificationInput!) { sendContactMethodVerification(input: $i) }' "{\"i\":{\"contactMethodID\":\"$cm\"}}" >/dev/null
has_code() { sms="$(phone | jq -r 'select(.title == "GoAlert code") | .message' | grep -o '[0-9]\{6\}' | tail -n 1)" && [ -n "$sms" ]; }
until_ok 90 "the code did not reach the phone: $(phone | tail -n 3)" has_code
gql 'mutation($i: VerifyContactMethodInput!) { verifyContactMethod(input: $i) }' "{\"i\":{\"contactMethodID\":\"$cm\",\"code\":$sms}}" >/dev/null
echo "contact method verified with the code from ntfy"

alert() { gql '{ alerts(input: {first: 50}) { nodes { alertID status summary } } }' | jq -r --arg s "$1" '[.alerts.nodes[] | select(.summary == $s)][0].status // empty'; }
opened() { [ -n "$(alert "The gate is open")" ]; }
until_ok 300 "the alert did not reach GoAlert" opened
# GateAlert may have fired before the contact method existed: GoAlert then notifies on the next escalation
paged() { phone | jq -e --arg t "$1" 'select(.title == $t and .priority == 5 and (.message | contains("http://localhost:8081/alerts/")))' >/dev/null; }
until_ok 420 "the phone got no page" paged "The gate is open"
echo "GateAlert went from Prometheus through Alertmanager and GoAlert to ntfy"

[ "$(code -X POST -d '{}' "$G/api/v2/prometheusalertmanager/incoming?token=00000000-0000-0000-0000-000000000000")" = 401 ] || fail "GoAlert takes alerts without the key"
[ "$(code "$N/oncall/json?poll=1")" = 403 ] || fail "anyone reads the pages"
[ "$(code -d fake "$N/oncall")" = 403 ] || fail "anyone sends pages"
[ "$(code -u "oncall:$phone_pw" -d fake "$N/oncall")" = 403 ] || fail "the reading login sends pages"

# the rule goes away: the alert closes, and the addresses and logins are unchanged
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
# Alertmanager keeps alerts in memory: it can only report the end of one that Prometheus has sent it again
known() { kubectl get --raw /api/v1/namespaces/default/services/oncall-alertmanager:9093/proxy/api/v2/alerts 2>/dev/null | jq -e '.[] | select(.labels.alertname == "GateAlert")' >/dev/null; }
until_ok 300 "Alertmanager does not get the alert again after the restart" known
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set-json 'ruleGroups=[]' --wait --timeout 15m >/dev/null
kubectl logs job/oncall-setup | tail -n 5
kubectl rollout restart statefulset/rtest-prometheus >/dev/null
kubectl rollout status statefulset/rtest-prometheus --timeout=300s >/dev/null
[ "$(secret oncall-goalert-urls alerts-url)" = "$alerts_url" ] || fail "the upgrade made another key"
[ "$(secret oncall-ntfy-login webhook-url)" = "$hook" ] || fail "the upgrade changed the ntfy login"
forward
closed() { [ "$(alert "The gate is open")" = StatusClosed ]; }
until_ok 600 "the alert did not close: $(alert "The gate is open")" closed
beat() { gql '{ services(input: {first: 5}) { nodes { heartbeatMonitors { lastState } } } }' | jq -r '.services.nodes[0].heartbeatMonitors[0].lastState'; }
healthy() { [ "$(beat)" = healthy ]; }
until_ok 240 "no sign of life from Prometheus: $(beat)" healthy

kubectl scale statefulset/oncall-alertmanager --replicas=0 >/dev/null
silent() { phone | jq -e 'select(.priority == 5 and (.title | startswith("Heartbeat")))' >/dev/null; }
until_ok 660 "nobody was paged about the silence: $(beat) $(phone | tail -n 3)" silent
echo "oncall-stack: alerts reach the phone and close, only with the key and the logins, over a restart and an upgrade; silence pages too: ok"
