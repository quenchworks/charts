#!/usr/bin/env bash
# node-maintenance-stack gate. Needs the kind cluster of scripts/kind-node-maintenance-stack.yaml. Passes when:
#   - every image is a QuenchWorks build,
#   - a line in a node's log becomes a node condition,
#   - a reboot request makes kured drain that node and run the reboot command,
#   - after the uncordon, descheduler brings a replica back to the node.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/node-maintenance-stack rel=rtest busybox=ghcr.io/quenchworks/images/busybox:1.38.0
fail() { echo "::error::$1"; exit 1; }
wait_for() { # <tries of 3s> <what> <command...>
  local n=$1 what=$2; shift 2
  for _ in $(seq "$n"); do "$@" && return 0; sleep 3; done
  fail "timed out: $what"
}

mapfile -t workers < <(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
[ "${#workers[@]}" = 2 ] || fail "expected two workers, got ${#workers[@]}"
node="${workers[0]}" other="${workers[1]}"
# kind nodes are containers named after the node; the custom monitor's log file must exist on each
for n in $(kubectl get nodes -o jsonpath='{.items[*].metadata.name}'); do docker exec "$n" sh -c ': > /var/log/qw-gate.log'; done

helm dependency build "$chart" >/dev/null
helm install "$rel" "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

cond() { kubectl get node "$node" -o jsonpath='{.status.conditions[?(@.type=="QwGateProblem")].status}'; }
cond_is() { [ "$(cond)" = "$1" ]; }
wait_for 40 "the monitor reports on $node" cond_is False
docker exec "$node" sh -c 'echo "$(date "+%b %e %H:%M:%S") qw-gate: fire in the gate" >> /var/log/qw-gate.log'
wait_for 40 "the log line became a node condition" cond_is True
echo "ok: a log line on $node set the QwGateProblem condition"

kubectl apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: { name: web }
spec:
  replicas: 2
  selector: { matchLabels: { app: web } }
  template:
    metadata: { labels: { app: web } }
    spec:
      terminationGracePeriodSeconds: 1
      topologySpreadConstraints:
        - { maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: ScheduleAnyway, labelSelector: { matchLabels: { app: web } } }
      containers:
        - name: web
          image: ${busybox}
          command: [busybox, sh, -c, "sleep 3600"]
          resources: { requests: { cpu: 10m, memory: 16Mi }, limits: { memory: 32Mi } }
EOF
placed() { # nodes of the running web pods, sorted, one line
  kubectl get pods -l app=web -o json \
    | jq -r '.items[] | select(.status.phase == "Running" and .metadata.deletionTimestamp == null) | .spec.nodeName' | sort | paste -sd' '
}
on() { [ "$(placed)" = "$1" ]; }
both="$(printf '%s\n' "$node" "$other" | sort | paste -sd' ')"
kubectl rollout status deploy/web --timeout=120s
wait_for 40 "one replica per worker before the reboot" on "$both"

lock() { kubectl get ds "$rel-kured" -o jsonpath='{.metadata.annotations.weave\.works/kured-node-lock}'; }
cordoned() { [ "$(kubectl get node "$node" -o jsonpath='{.spec.unschedulable}')" = true ]; }
rebooted() { grep -q 'Invoking command: \[/usr/bin/nsenter' <<<"$(kubectl logs -l app.kubernetes.io/name=kured --tail=-1)"; }
released() { [ -z "$(lock)" ] && ! cordoned; }
docker exec "$node" touch /var/run/reboot-required
wait_for 60 "kured cordoned $node" cordoned
wait_for 60 "the reboot command ran" rebooted
wait_for 40 "both replicas on $other after the drain" on "$other $other"
echo "ok: kured drained $node and ran the reboot command; both replicas are on $other"

# a real reboot clears the file and restarts the kured pod
docker exec "$node" rm -f /var/run/reboot-required
kubectl delete pod -l app.kubernetes.io/name=kured --field-selector "spec.nodeName=$node" --wait=false
wait_for 60 "kured uncordoned $node" released
wait_for 60 "descheduler brought a replica back to $node" on "$both"
echo "ok: $node is back in service and descheduler moved a replica to it"

for c in kured descheduler node-problem-detector; do
  if grep -Ei 'forbidden|cannot (get|list|patch|update)' <<<"$(kubectl logs -l app.kubernetes.io/name=$c --tail=-1)"; then fail "$c has permission errors"; fi
done
echo "node-maintenance-stack: found a problem, drained and rebooted one node, rebalanced: ok"
