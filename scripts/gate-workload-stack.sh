#!/usr/bin/env bash
# workload-stack gate, on the current kind cluster, with one real Deployment for each case. Passes when:
#   - every image is a QuenchWorks build, and the stack may read the four kinds but not Secrets,
#   - the crashing, memory-hungry, image-less, Secret-less and homeless Deployments raise exactly their alerts, and a
#     healthy one raises none,
#   - every dashboard query has data,
#   - after a repair the alerts end, and a new rule takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/workload-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.brokenAfterMinutes=2 --set alerts.notReadyAfterMinutes=3)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:workload-kube-state-metrics 2>/dev/null || true; }
[ "$(can list pods)$(can list deployments.apps)$(can list statefulsets.apps)$(can list daemonsets.apps)" = yesyesyesyes ] || fail "cannot read the workloads"
[ "$(can list secrets)$(can list configmaps)$(can delete pods)$(can create pods --subresource=exec)" = nononono ] || fail "the stack may do more than read the workloads"

kubectl create namespace work >/dev/null
app() { # name, image, command (JSON), further container fields, further Pod fields
  kubectl apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: Deployment
metadata: { name: $1, namespace: work }
spec:
  selector: { matchLabels: { app: $1 } }
  template:
    metadata: { labels: { app: $1 } }
    spec:
      terminationGracePeriodSeconds: 1
      ${5:-}
      containers: [{ name: $1, image: "$2", command: $3 ${4:-} }]
Y
}
run='[sleep, "7200"]'
app good "$BB" "$run"
app crash "$BB" '[sh, -c, "sleep 3; exit 1"]'
app oom "$BB" '[sh, -c, "sleep 45; tail /dev/zero"]' ', resources: { limits: { memory: 24Mi } }'
app noimage ghcr.io/quenchworks/images/busybox:does-not-exist "$run"
app nosecret "$BB" "$run" ', envFrom: [{ secretRef: { name: does-not-exist } }]'
app nonode "$BB" "$run" "" 'nodeSelector: { does-not: exist }'

kubectl port-forward svc/workload-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.workload//(if .pod then .pod|split("-")[0] else "-" end))' | LC_ALL=C sort -u; }
# "crash" and "oom" are ready for a moment between two crashes: whether they also count as not ready, and "oom" also as
# crashing, depends on that moment. Their own alert is what is tested.
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do
    got="$(alerts | grep -vxE 'PodCrashLooping/oom|WorkloadNotReady/(oom|crash)' || true)"
    [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5
  done
  echo "expected: $2"; echo "got: $got"; kubectl -n work get pods; return 1
}
all="$(printf '%s
' ContainerCannotStart/nosecret ImagePullFailed/noimage OutOfMemory/oom PodCrashLooping/crash PodHasNoNode/nonode WorkloadNotReady/{noimage,nonode,nosecret})"
want 900 "$all" || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  e="${e//\$namespace/.*}"; e="${e//\$__rate_interval/5m}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/workloads | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 9 ] || fail "$n dashboard queries, expected 9"
echo "$n dashboard queries have data"
q 'max by (container, reason) (kube_pod_container_status_waiting_reason{namespace="work"} == 1)' | jq -r '.data.result[].metric|.container+": "+.reason'

app crash "$BB" "$run"; app oom "$BB" "$run"; app noimage "$BB" "$run"; app nonode "$BB" "$run"
kubectl -n work create secret generic does-not-exist --from-literal=a=b >/dev/null
for d in crash oom noimage nosecret nonode; do kubectl -n work rollout status "deployment/$d" --timeout=300s >/dev/null; done
want 1200 "" || fail "the alerts did not end"
[ -z "$(alerts)" ] || { alerts; sleep 300; [ -z "$(alerts)" ] || fail "an alert of a repaired Deployment did not end"; }

before="$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set-json 'ruleGroups=[{"name":"mine","rules":[{"alert":"Mine","expr":"vector(1)"}]}]' --wait --timeout 10m >/dev/null
want 600 "Mine/-" || fail "a new rule has no effect"
[ "$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
if kubectl logs deploy/workload-kube-state-metrics | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "workload-stack gate passed"
