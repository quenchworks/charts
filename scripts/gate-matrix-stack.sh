#!/usr/bin/env bash
# matrix-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - Element serves settings that point at the homeserver, and the homeserver accepts browsers from another address,
#   - one user sends a message and another reads it, also after Synapse and PostgreSQL restart,
#   - nobody can sign up.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/matrix-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

pw="Gate-$RANDOM-$RANDOM"
kubectl exec deploy/rtest-synapse -- register_new_matrix_user -c /tmp/homeserver.yaml --admin -u alice -p "$pw" http://localhost:8008
kubectl exec deploy/rtest-synapse -- register_new_matrix_user -c /tmp/homeserver.yaml --no-admin -u bob -p "$pw" http://localhost:8008

hpf="" epf=""
trap 'kill $hpf $epf 2>/dev/null || true' EXIT
kubectl port-forward svc/rtest-element-web 18080:80 >/tmp/pf-e.log 2>&1 & epf=$!
homeserver() {
  [ -z "$hpf" ] || kill "$hpf" 2>/dev/null || true
  kubectl port-forward svc/rtest-synapse 18008:8008 >/tmp/pf-h.log 2>&1 & hpf=$!
  for _ in $(seq 60); do curl -fsS -o /dev/null http://127.0.0.1:18008/health 2>/dev/null && return 0; sleep 2; done
  fail "Synapse does not answer"
}
homeserver
cfg="$(curl -fsS --retry 10 --retry-connrefused --retry-delay 2 http://127.0.0.1:18080/config.json)"
[ "$(jq -r .brand <<<"$cfg")" = "Gate Chat" ] || fail "elementConfig is not in config.json: $cfg"
[ "$(jq -r '.default_server_config."m.homeserver".server_name' <<<"$cfg")" = quench-ci.test ] || fail "wrong server name: $cfg"
hs="$(jq -r '.default_server_config."m.homeserver".base_url' <<<"$cfg")"
echo "Element points at $hs"
curl -fsS -D - -o /dev/null -X OPTIONS -H 'Origin: http://127.0.0.1:18080' -H 'Access-Control-Request-Method: POST' "$hs/_matrix/client/v3/login" | tr -d '\r' | grep -i '^access-control-allow-origin: \*$' || fail "Synapse refuses a browser on Element's address"

api() { # <token or ""> <method> <path> [json]
  curl -sS -X "$2" ${1:+-H "Authorization: Bearer $1"} -H 'Content-Type: application/json' ${4:+-d "$4"} "$hs/_matrix/client/v3/$3"
}
login() { api "" POST login "$(jq -n --arg u "$1" --arg p "$pw" '{type:"m.login.password",identifier:{type:"m.id.user",user:$u},password:$p}')" | jq -r '.access_token // empty'; }
alice="$(login alice)" bob="$(login bob)"
[ -n "$alice" ] && [ -n "$bob" ] || fail "a user cannot sign in"
room="$(api "$alice" POST createRoom '{"preset":"private_chat","invite":["@bob:quench-ci.test"]}' | jq -r '.room_id // empty')"
[ -n "$room" ] || fail "no room"
r="${room//!/%21}"; r="${r//:/%3A}"
api "$bob" POST "rooms/$r/join" '{}' | jq -e .room_id >/dev/null || fail "bob cannot join"
api "$alice" PUT "rooms/$r/send/m.room.message/gate1" '{"msgtype":"m.text","body":"hello bob"}' | jq -e .event_id >/dev/null || fail "alice cannot send"
reads() { api "$bob" GET "rooms/$r/messages?dir=b&limit=20" | jq -e '[.chunk[] | select(.sender == "@alice:quench-ci.test") | .content.body] | index("hello bob") != null' >/dev/null; }
reads || fail "bob does not see the message"
out="$(curl -sS -w ' %{http_code}' -H 'Content-Type: application/json' -d '{"username":"eve","password":"let-me-in-2026"}' "$hs/_matrix/client/v3/register")"
grep -q 'M_FORBIDDEN.* 403$' <<<"$(tr '\n' ' ' <<<"$out" | sed 's/ $//')" || fail "sign-up is not refused: $out"

kubectl delete pod -l app.kubernetes.io/instance=rtest,app.kubernetes.io/name=postgresql --wait
kubectl delete pod -l app.kubernetes.io/instance=rtest,app.kubernetes.io/name=synapse --wait
kubectl rollout status statefulset/rtest-postgresql --timeout=300s
kubectl rollout status deployment/rtest-synapse --timeout=600s
homeserver
reads || fail "the message is gone after a restart"
echo "matrix-stack: Element points at Synapse, a message goes from one user to another and survives a restart, sign-up closed: ok"
