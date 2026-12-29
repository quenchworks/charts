#!/usr/bin/env bash
# dkron gate, on the current kind cluster. Usage: gate-dkron.sh [chart folder]. Passes when:
#   - three servers choose one leader, and the web UI and the metrics are there,
#   - only the pod that networkPolicy.from names reaches the API, and a node without the gossip key cannot join,
#   - a job with the tag pool=agent:1 runs once per tick, on the agent, and the default time zone counts,
#   - the schedule goes on and results are recorded after the leader crashes, after all servers stop at once, after all
#     crash at once, and after an upgrade, with the job and the gossip key kept.
set -euo pipefail
chart="${1:-quench/dkron}"; W=http://localhost:18080; pf=""; n=rtest-dkron
image="$(awk '/repository:/{r=$2} /digest:/{gsub(/"/,"",$2); print r"@"$2; exit}' "$chart/values.yaml")"
fail() { echo "::error::$*"; kubectl get pods -o wide; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap stop EXIT
up() { # every server is ready, then a port-forward to one of them
  stop; kubectl rollout status "statefulset/$n" --timeout=300s >/dev/null
  kubectl port-forward "pod/$n-1" 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS -o /dev/null --retry 40 --retry-delay 1 --retry-all-errors "$W/v1/leader" 2>/dev/null || fail "no leader"
}
# a follower answers from its own copy, which can be a moment behind the leader
get() { curl -fsS --retry 10 --retry-delay 1 --retry-all-errors "$W$1" 2>/dev/null || fail "no answer for $1"; }
runs() { get /v1/jobs/tick | jq .success_count; }
goes_on() { # results of new runs arrive
  local a b; a="$(runs)"; [ "$a" -ge "${1:-0}" ] || fail "history lost: $a runs, there were ${1:-0}"
  for _ in $(seq 1 120); do b="$(runs)"; [ "$b" -ge $((a + 3)) ] && return; sleep 1; done
  fail "the schedule stopped: $a -> $b"
}
leader() { curl -fsS "$W/v1/leader" | jq -r .Name; }
servers() { kubectl get pods -l app.kubernetes.io/instance=rtest,app.kubernetes.io/component=server "$@"; }

helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null; up
[ "$(servers -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
for _ in $(seq 1 30); do [ "$(curl -fsS "$W/v1/members" | jq '[.[]|select(.Status==1)]|length')" = 4 ] && break; sleep 2; done
[ "$(curl -fsS "$W/v1/members" | jq '[.[]|select(.Status==1)]|length')" = 4 ] || fail "not three servers and one agent: $(curl -fsS "$W/v1/members")"
case "$(curl -fsS "$W/ui/")" in *assets/index-*.js*) ;; *) fail "no web UI" ;; esac
m="$(curl -fsS "$W/metrics")"; case "$m" in *dkron_*) ;; *) fail "no metrics" ;; esac

# who reaches what
kubectl run friend --image="$image" --labels=app=friend --command -- sleep 3600 >/dev/null
kubectl run stranger --image="$image" --command -- sleep 3600 >/dev/null
kubectl wait --for=condition=Ready pod/friend pod/stranger --timeout=120s >/dev/null
kubectl exec friend -- curl -fsS -m 10 -o /dev/null "http://$n:8080/v1/leader" || fail "networkPolicy.from does not let its peer in"
if kubectl exec stranger -- curl -s -m 5 -o /dev/null "http://$n:8080/v1/leader" 2>/dev/null; then fail "a stranger reaches the API"; fi
if kubectl exec stranger -- curl -s -m 5 -o /dev/null "telnet://$n-0.$n-headless:6868" </dev/null 2>/dev/null; then fail "a stranger reaches the RPC port"; fi
# the labels of the release open the network, but not the cluster
kubectl run intruder --image="$image" --labels="app.kubernetes.io/name=dkron,app.kubernetes.io/instance=rtest" -- \
  agent --node-name=intruder --retry-interval=2s "--retry-join=$n-0.$n-headless:8946" >/dev/null
kubectl wait --for=condition=Ready pod/intruder --timeout=60s >/dev/null; sleep 15
[ "$(curl -fsS "$W/v1/members" | jq '[.[]|select(.Name=="intruder")]|length')" = 0 ] || fail "a node without the gossip key joined"
[ "$(kubectl get pod intruder -o jsonpath='{.status.phase}')" = Running ] || fail "the intruder did not even run"
kubectl delete pod intruder --now >/dev/null

job() { curl -fsS -o /dev/null -X POST "$W/v1/jobs" -H 'Content-Type: application/json' -d "$1" || fail "cannot create a job"; }
job '{"name":"tick","schedule":"@every 2s","tags":{"pool":"agent:1"},"executor":"shell","executor_config":{"shell":"true","command":"echo quench-$HOSTNAME"}}'
job '{"name":"morning","schedule":"0 0 7 * * *","executor":"shell","executor_config":{"command":"true"}}'
next="$(get /v1/jobs/morning | jq -r .next)"
[ "$(date -u -d "$next" +%H:%M)" = 04:00 ] || fail "07:00 in Amman became $next"
goes_on
agent="$(kubectl get pods -l app.kubernetes.io/component=agent -o jsonpath='{.items[0].metadata.name}')"
x="$(curl -fsS "$W/v1/jobs/tick/executions")"
[ "$(jq -r '[.[].node_name]|unique|join(",")' <<<"$x")" = "$agent" ] || fail "the job ran elsewhere: $(jq -c '[.[].node_name]' <<<"$x")"
case "$x" in *"quench-$agent"*) ;; *) fail "no output" ;; esac

old="$(leader)"; before="$(runs)"; kubectl delete pod "$old" --grace-period=0 --force >/dev/null 2>&1
for _ in $(seq 1 60); do now="$(kubectl exec friend -- curl -s -m 3 "http://$n:8080/v1/leader" | jq -r '.Name // empty' 2>/dev/null || true)"; [ -n "$now" ] && [ "$now" != "$old" ] && break; sleep 1; done
[ -n "$now" ] && [ "$now" != "$old" ] || fail "no new leader after $old"
sleep 5; up; goes_on "$before"
for how in --wait=true "--grace-period=0 --force"; do
  # shellcheck disable=SC2086
  before="$(runs)"; servers -o name | xargs kubectl delete $how >/dev/null 2>&1; sleep 5; up; goes_on "$before"
done
key="$(kubectl get secret "$n" -o jsonpath='{.data.encrypt}')"; before="$(runs)"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set logLevel=warn --wait --timeout 8m >/dev/null; up
[ "$(kubectl get secret "$n" -o jsonpath='{.data.encrypt}')" = "$key" ] || fail "the gossip key changed"
goes_on "$before"
[ "$(curl -fsS "$W/v1/members" | jq '[.[]|select(.Status==1)]|length')" = 4 ] || fail "nodes are missing: $(curl -fsS "$W/v1/members" | jq -c '[.[]|[.Name,.Status]]')"
for i in 0 1 2; do kubectl exec "$n-$i" -- curl -fsS -o /dev/null "http://localhost:8080/v1/leader" || fail "$n-$i knows no leader"; done
echo "dkron: three servers and an agent, closed API and gossip, jobs on the agent, history kept through a crashed leader, two full restarts and an upgrade"
