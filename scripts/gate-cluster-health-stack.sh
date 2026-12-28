#!/usr/bin/env bash
# cluster-health-stack gate, on the current kind cluster. The six single stacks have the deep tests of their alerts; this
# one shows that they work together.
# Passes when:
#   - the rules and dashboards are the ones of the single stacks,
#   - every image is a QuenchWorks build, and the stack can read neither Secrets nor ConfigMaps,
#   - a healthy cluster raises no alert,
#   - one real case for each of the six groups raises exactly its alerts, at one Alertmanager,
#   - all seven dashboards load, every query is valid, and the first one counts each group,
#   - after the repair the alerts end, and a group that is turned off is gone, all without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/cluster-health-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }
tmp="$(mktemp -d)"
scripts/sync-cluster-health.py --check

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml")
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 6 ] || fail "expected six images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "${@:2}" --as "system:serviceaccount:default:$1" 2>/dev/null || true; }
state=cluster-health-kube-state-metrics; prom=cluster-health-prometheus
[ "$(can $state list pods -A)$(can $state list cronjobs.batch -A)$(can $state list nodes)$(can $prom get nodes --subresource=metrics)$(can $prom get /metrics)" = yesyesyesyesyes ] || fail "the stack cannot read what it needs"
[ "$(can $state list secrets -A)$(can $state list configmaps -A)$(can $state delete pods -A)$(can $prom list secrets)$(can $prom get nodes --subresource=proxy)$(can $prom list pods -n kube-system)" = nononononono ] || fail "the stack may do more than it needs"

kubectl port-forward svc/cluster-health-alertmanager 19097:9093 >/dev/null 2>&1 & p1=$!
kubectl port-forward svc/rtest-grafana 13004:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & p2=$!
trap 'kill $p1 $p2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
P=http://127.0.0.1:13004/api/datasources/proxy/uid/prometheus/api/v1
q() { gf -G --data-urlencode "query=$1" "$P/query"; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19097/api/v2/alerts?active=true' | jq -r '.[].labels.alertname' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5; done
  echo "expected: $(tr '\n' ' ' <<<"$2")"; echo "got: $(tr '\n' ' ' <<<"$got")"
  q 'ALERTS' | jq -c '.data.result[].metric|del(.__name__,.job,.uid)'; q 'up' | jq -c '.data.result[]|[.metric.job,.metric.instance,.value[1]]'; return 1
}
# every source is read, and nothing is wrong for longer than the shortest alert takes
end=$((SECONDS+240))
until [ "$(q 'count(count by (job) (up == 1))' | jq -r '.data.result[0].value[1]//"0"')" = 5 ] && [ "$(q 'count(up == 0)' | jq '.data.result|length')" = 0 ]; do
  [ $SECONDS -lt $end ] || { q up | jq -c '.data.result[]|[.metric.job,.metric.instance,.value[1]]'; fail "not every source is read"; }; sleep 5
done
sleep 330
want 10 "" || fail "a healthy cluster raised an alert"

# one case for each group. The limits for volumes and nodes are so strict that the real numbers of this machine break them
before="$(kubectl get pod cluster-health-prometheus-0 -o jsonpath='{.metadata.uid}')"
kubectl create namespace work >/dev/null; kubectl create namespace hooked >/dev/null; kubectl create namespace full >/dev/null
node="$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')"
docker exec "$node" mkdir -p /mnt/vol
kubectl apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: Deployment
metadata: { name: noimage, namespace: work }
spec:
  selector: { matchLabels: { app: noimage } }
  template:
    metadata: { labels: { app: noimage } }
    spec: { containers: [{ name: c, image: "ghcr.io/quenchworks/images/busybox:does-not-exist", command: [sleep, "7200"] }] }
---
apiVersion: batch/v1
kind: CronJob
metadata: { name: bad, namespace: work }
spec:
  schedule: "* * * * *"
  concurrencyPolicy: Forbid
  jobTemplate: { spec: { backoffLimit: 0, template: { spec: { restartPolicy: Never, containers: [{ name: c, image: "$BB", command: ["false"] }] } } } }
---
apiVersion: v1
kind: ResourceQuota
metadata: { name: team, namespace: full }
spec: { hard: { pods: "1" } }
---
apiVersion: v1
kind: Pod
metadata: { name: one, namespace: full }
spec: { containers: [{ name: c, image: "$BB", command: [sleep, "7200"] }] }
---
apiVersion: v1
kind: PersistentVolume
metadata: { name: vol }
spec:
  capacity: { storage: 1Gi }
  accessModes: [ReadWriteOnce]
  storageClassName: gate
  local: { path: /mnt/vol }
  nodeAffinity: { required: { nodeSelectorTerms: [{ matchExpressions: [{ key: kubernetes.io/hostname, operator: In, values: [$node] }] }] } }
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: data, namespace: work }
spec: { storageClassName: gate, accessModes: [ReadWriteOnce], resources: { requests: { storage: 1Gi } } }
---
apiVersion: v1
kind: Pod
metadata: { name: app, namespace: work }
spec:
  containers: [{ name: c, image: "$BB", command: [sleep, "7200"], volumeMounts: [{ name: d, mountPath: /data }] }]
  volumes: [{ name: d, persistentVolumeClaim: { claimName: data } }]
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingWebhookConfiguration
metadata: { name: blocked }
webhooks:
  - name: blocked.example.com
    clientConfig: { service: { name: nowhere, namespace: hooked, path: /, port: 443 } }
    rules: [{ apiGroups: [""], apiVersions: [v1], operations: [CREATE], resources: [configmaps] }]
    namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: hooked } }
    failurePolicy: Fail
    timeoutSeconds: 2
    sideEffects: None
    admissionReviewVersions: [v1]
Y
kubectl -n work wait pod/app --for=condition=Ready --timeout=300s >/dev/null
strict=(--set alerts.workloads.brokenAfterMinutes=1 --set alerts.workloads.notReadyAfterMinutes=2 --set alerts.volumes.freePercent=99 --set alerts.nodes.memoryFreePercent=99)
helm upgrade rtest "$chart" "${flags[@]}" "${strict[@]}" --wait --timeout 10m >/dev/null
# often enough for WebhookBlocksRequests, too seldom for ApiErrors
refuse() { while :; do kubectl -n hooked create configmap c >/dev/null 2>&1 || true; sleep 45; done; }
refuse & p3=$!
trap 'kill $p1 $p2 $p3 2>/dev/null || true' EXIT
# ext4 has a fixed number of inodes, and more than 1% of them in use breaks the strict limit too; btrfs has no such number
inodes="$(docker exec "$node" stat -f -c '%c %d' /mnt/vol | awk '$1 > 0 && 100*$2/$1 < 99 { print "VolumeInodesAlmostGone" }')"
all="$(printf '%s\n' CronJobFailed ImagePullFailed NodeMemoryLow QuotaAlmostFull VolumeAlmostFull $inodes WebhookBlocksRequests WorkloadNotReady)"
want 1500 "$all" || fail "the wrong alerts are active"

n=0
for uid in cluster workloads cronjobs scaling volumes nodes api; do
  data=0
  while IFS= read -r e; do
    e="${e//\$namespace/.*}"; e="${e//\$node/.*}"; e="${e//\$__rate_interval/5m}"
    q "$e" > "$tmp/q.json"; [ "$(jq -r .status "$tmp/q.json")" = success ] || fail "bad query on the dashboard $uid: $e"
    has="$(jq '.data.result|length' "$tmp/q.json")"; [ "$has" -gt 0 ] && data=$((data+1))
    [ "$uid" != cluster ] || [ "$has" -gt 0 ] || fail "the first dashboard misses a group: $e"
    n=$((n+1))
  done < <(gf "http://127.0.0.1:13004/api/dashboards/uid/$uid" | jq -r '.dashboard.panels[].targets[].expr')
  [ "$data" -gt 0 ] || fail "the dashboard $uid has no data"
  echo "dashboard $uid: $data queries have data"
done
echo "$n dashboard queries are valid"

# the repair, and the limits as they were
kill $p3; kubectl delete validatingwebhookconfiguration blocked >/dev/null
kubectl -n work delete deployment/noimage cronjob/bad >/dev/null; kubectl delete namespace full >/dev/null; kubectl -n work delete jobs --all >/dev/null
# without --reset-values, Helm keeps the strict limits when it gets an empty values file
helm upgrade rtest "$chart" "${flags[@]}" --reset-values --wait --timeout 10m >/dev/null
want 1500 "" || fail "the alerts did not end"
helm upgrade rtest "$chart" "${flags[@]}" --set alerts.nodes.enabled=false --set alerts.api.enabled=false --wait --timeout 10m >/dev/null
groups=""
for _ in $(seq 60); do groups="$(gf "$P/rules" | jq -r '.data.groups[].file' | xargs -n1 basename | LC_ALL=C sort -u | tr '\n' ' ')"; [ "$groups" = "cluster.yml cronjobs.yml scaling.yml volumes.yml workloads.yml " ] && break; sleep 5; done
[ "$groups" = "cluster.yml cronjobs.yml scaling.yml volumes.yml workloads.yml " ] || fail "a group that is off is still there: $groups"
[ "$(kubectl get pod cluster-health-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
if kubectl logs cluster-health-prometheus-0 | grep -iE "forbidden|level=error" | grep -v "Error sending alerts"; then fail "Prometheus reports an error"; fi
if kubectl logs deploy/cluster-health-kube-state-metrics | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "cluster-health-stack gate passed"
