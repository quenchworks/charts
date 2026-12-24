#!/usr/bin/env bash
# node-health-stack gate, on a kind cluster with a control plane and a worker. Passes when:
#   - every image is a QuenchWorks build, and the ServiceAccounts may read nodes and their own Pods but not Secrets,
#   - both nodes are measured, and two healthy nodes raise no alert,
#   - a really full disk, a stopped kubelet and two lines in the kernel log raise exactly their alerts,
#   - every dashboard query has data,
#   - after a repair the alerts end, and a cordoned node that stops stays quiet.
# Too little memory and a wrong clock are covered by rule tests only.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/node-health-stack
fail() { echo "::error::$1"; exit 1; }
worker="$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].metadata.name}')"
cp="$(kubectl get nodes -l node-role.kubernetes.io/control-plane -o jsonpath='{.items[0].metadata.name}')"

# everything but the DaemonSets goes to the control plane, which keeps running
kubectl taint node "$cp" node-role.kubernetes.io/control-plane- >/dev/null
kubectl cordon "$worker" >/dev/null
helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.notReadyAfterMinutes=1 --set alerts.diskFreePercent=1)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
kubectl uncordon "$worker" >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 6 ] || fail "expected six images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "${@:2}" --as "system:serviceaccount:default:$1" 2>/dev/null || true; }
[ "$(can node-kube-state-metrics list nodes)$(can node-prometheus list pods -n default)" = yesyes ] || fail "cannot read nodes and Pods"
[ "$(can node-kube-state-metrics list secrets -A)$(can node-kube-state-metrics patch nodes)$(can node-prometheus list pods -A)$(can node-prometheus list secrets -n default)" = nononono ] || fail "the stack may do more than read"

kubectl port-forward svc/node-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r --arg w "$worker" --arg c "$cp" '.[].labels|.alertname+"/"+(if .node==$w then "worker" elif .node==$c then "control" else "-" end)+"/"+(.condition//.reason//.device//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5; done
  echo "expected: $2"; echo "got: $got"; return 1
}
end=$((SECONDS+180))
until [ "$(q 'count(up{job=~"node-exporter|node-problem-detector"} == 1)' | jq -r '.data.result[0].value[1]')" = 4 ]; do
  [ $SECONDS -lt $end ] || { q up | jq -c '.data.result[]|[.metric,.value[1]]'; fail "not every node is measured"; }; sleep 5
done
sleep 240
want 10 "" || fail "a healthy node raised an alert"

# a real disk of 64 MiB, full. The loop device belongs to the kernel of the runner; the node may lack its device file
truncate -s 64M /tmp/full.img && mkfs.ext4 -q /tmp/full.img
dev="$(sudo losetup -f --show /tmp/full.img)"
docker exec "$worker" sh -c "[ -b $dev ] || mknod $dev b 7 ${dev#/dev/loop}; mkdir -p /mnt/full && mount $dev /mnt/full && { dd if=/dev/zero of=/mnt/full/f bs=1M 2>/dev/null; df /mnt/full; }"
# the nodes of kind share one kernel log
docker exec "$worker" sh -c 'echo "task qw-gate:4242 blocked for more than 120 seconds." > /dev/kmsg; echo "Remounting filesystem read-only" > /dev/kmsg'
logged=$SECONDS
docker exec "$worker" systemctl stop kubelet
want 900 "$(printf '%s\n' "NodeDiskAlmostFull/worker/$dev" NodeHasProblem/{control,worker}/ReadonlyFilesystem NodeKernelProblem/{control,worker}/TaskHung NodeNotReady/worker/-)" \
  || want 1 "$(printf '%s\n' "NodeDiskAlmostFull/worker/$dev" NodeHasProblem/control/ReadonlyFilesystem NodeKernelProblem/{control,worker}/TaskHung NodeNotReady/worker/-)" \
  || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  e="${e//\$node/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/nodes | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 15 ] || fail "$n dashboard queries, expected 15"
echo "$n dashboard queries have data"

docker exec "$worker" sh -c 'systemctl start kubelet; umount /mnt/full'; sudo losetup -d "$dev"
kubectl wait --for=condition=Ready "node/$worker" --timeout=180s >/dev/null
# node-problem-detector reads the last five minutes of the log again when it starts
while [ $((SECONDS-logged)) -lt 330 ]; do sleep 5; done
kubectl rollout restart ds/rtest-node-problem-detector >/dev/null
kubectl rollout status ds/rtest-node-problem-detector --timeout=300s >/dev/null
want 1800 "" || fail "the alerts did not end"

kubectl cordon "$worker" >/dev/null
docker exec "$worker" systemctl stop kubelet
kubectl wait --for=condition=Ready=Unknown "node/$worker" --timeout=180s >/dev/null
sleep 180
want 10 "" || fail "a cordoned node raised an alert"
docker exec "$worker" systemctl start kubelet
if kubectl logs deploy/node-kube-state-metrics | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "node-health-stack gate passed"
