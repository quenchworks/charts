#!/usr/bin/env bash
# scaling-health-stack gate, on the current kind cluster, with a real metrics-server and a real case for each alert.
# Passes when:
#   - every image is a QuenchWorks build, and the stack may read the four kinds but not Pods or Secrets,
#   - an autoscaler at its limit, one without a metric, one without a target, a full quota that refuses Pods and a budget
#     that lets no Pod leave raise exactly their alerts,
#   - an autoscaler at its minimum, one of a fixed size, a paused one, a quota of 0, a good and an empty budget raise none,
#   - every dashboard query has data,
#   - after a repair the alerts end, and a new limit takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/scaling-health-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.atLimitAfterMinutes=2 --set alerts.drainBlockedAfterMinutes=2)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:scaling-kube-state-metrics 2>/dev/null || true; }
[ "$(can list horizontalpodautoscalers.autoscaling)$(can list resourcequotas)$(can list poddisruptionbudgets.policy)$(can list deployments.apps)" = yesyesyesyes ] || fail "cannot read the four kinds"
[ "$(can list secrets)$(can list pods)$(can patch deployments.apps)$(can delete poddisruptionbudgets.policy)" = nononono ] || fail "the stack may do more than read the four kinds"

helm dependency build quench/metrics-server >/dev/null
helm install metrics quench/metrics-server -n kube-system --set kubelet.insecureTLS=true --wait --timeout 5m >/dev/null

kubectl create namespace work >/dev/null; kubectl create namespace full >/dev/null
app() { # namespace, name, replicas ("" leaves them to the autoscaler), command (JSON), requests and limits (JSON)
  kubectl apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: Deployment
metadata: { name: $2, namespace: $1 }
spec:
  ${3:+replicas: $3}
  selector: { matchLabels: { app: $2 } }
  template:
    metadata: { labels: { app: $2 } }
    spec:
      terminationGracePeriodSeconds: 1
      containers: [{ name: app, image: "$BB", command: $4, resources: $5 }]
Y
}
hpa() { # name, minimum, maximum
  kubectl apply -f - >/dev/null <<Y
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: { name: $1, namespace: work }
spec:
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: $1 }
  minReplicas: $2
  maxReplicas: $3
  behavior: { scaleDown: { stabilizationWindowSeconds: 0 } }
  metrics: [{ type: Resource, resource: { name: cpu, target: { type: Utilization, averageUtilization: 50 } } }]
Y
}
pdb() { # name, app, rule
  kubectl apply -f - >/dev/null <<Y
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: { name: $1, namespace: work }
spec: { $3, selector: { matchLabels: { app: $2 } } }
Y
}
idle='[sleep, "7200"]'; busy='[sh, -c, "while :; do :; done"]'
small='{ requests: { cpu: 10m }, limits: { cpu: 50m } }'
app work busy "" "$busy" "$small";  hpa busy 1 2
app work nometric "" "$idle" '{}';  hpa nometric 1 3
hpa notarget 1 3
app work quiet "" "$idle" "$small"; hpa quiet 2 4
app work fixed "" "$busy" "$small"; hpa fixed 1 1
app work paused 0 "$idle" "$small"; hpa paused 1 3
pdb stuck nometric "minAvailable: 1"
pdb good quiet "maxUnavailable: 1"
pdb empty nobody "minAvailable: 1"
quota() { kubectl create quota "$1" -n "$2" --hard="$3" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }
quota team full pods=2
quota nogpu work requests.nvidia.com/gpu=0
app full toomany 3 "$idle" "$small"

kubectl port-forward svc/scaling-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.horizontalpodautoscaler//.deployment//.poddisruptionbudget//.resourcequota//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5; done
  echo "expected: $2"; echo "got: $got"; kubectl get hpa,pdb,quota,deploy -n work; kubectl get quota,deploy -n full
  q 'kube_horizontalpodautoscaler_status_condition == 1' | jq -r '.data.result[].metric|.horizontalpodautoscaler+" "+.condition+" "+.status'; return 1
}
all="$(printf '%s\n' AutoscalerAtLimit/busy AutoscalerBroken/nometric AutoscalerBroken/notarget DrainBlocked/stuck PodsRefused/toomany QuotaAlmostFull/team)"
want 1200 "$all" || fail "the wrong alerts are active"
# the silent ones really are in the state that must stay silent
cond() { kubectl -n work get hpa "$1" -o jsonpath="{.status.conditions[?(@.type==\"$2\")].reason}"; }
[ "$(cond quiet ScalingLimited)/$(cond fixed ScalingLimited)/$(cond paused ScalingActive)" = TooFewReplicas/TooManyReplicas/ScalingDisabled ] || fail "a silent case is not in its state: $(cond quiet ScalingLimited) $(cond fixed ScalingLimited) $(cond paused ScalingActive)"
# a drain asks for an eviction: the stuck budget refuses it, the good one does not
evict() { p="$(kubectl -n work get pod -l "app=$1" -o jsonpath='{.items[0].metadata.name}')"; echo "{\"apiVersion\":\"policy/v1\",\"kind\":\"Eviction\",\"metadata\":{\"name\":\"$p\",\"namespace\":\"work\"}}" | kubectl create --raw "/api/v1/namespaces/work/pods/$p/eviction?dryRun=All" -f - 2>&1 || true; }
case "$(evict nometric)" in *"disruption budget"*) ;; *) fail "the stuck budget did not refuse an eviction" ;; esac
case "$(evict quiet)" in *Success*) ;; *) fail "the good budget refused an eviction" ;; esac

n=0
while IFS= read -r e; do
  q "${e//\$namespace/.*}" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/scaling | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 16 ] || fail "$n dashboard queries, expected 16"
echo "$n dashboard queries have data"

app work busy "" "$idle" "$small"; app work nometric "" "$idle" "$small"
kubectl -n work delete hpa notarget >/dev/null; pdb stuck2 nometric "maxUnavailable: 1"; kubectl -n work delete pdb stuck >/dev/null
quota team full pods=10
want 1200 "" || fail "the alerts did not end"

before="$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set alerts.quotaPercent=20 --wait --timeout 10m >/dev/null
want 1200 "QuotaAlmostFull/team" || fail "the new limit has no effect"
[ "$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
if kubectl logs deploy/scaling-kube-state-metrics | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "scaling-health-stack gate passed"
