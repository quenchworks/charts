#!/usr/bin/env bash
# api-health-stack gate, on the current kind cluster, with a real case for each alert that a cluster can cause.
# Passes when:
#   - every image is a QuenchWorks build, and the stack may read the metrics of the API server but no Secrets,
#   - the rule for a removed API, which no current cluster can cause, passes a promtool test,
#   - webhooks that worked, then a blocked and a skipped one, an API extension that is down and a slow API raise exactly
#     their alerts, and a webhook that says no on purpose raises none,
#   - every dashboard query has data,
#   - after a repair the alerts end, and a new limit takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/api-health-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml")
tmp="$(mktemp -d)"; chmod 755 "$tmp"
helm template x "$chart" "${flags[@]}" --show-only templates/config.yaml | python3 -c 'import sys,yaml; print(next(d for d in yaml.safe_load_all(sys.stdin) if d and "rules" in d["metadata"]["name"])["data"]["api.yml"])' > "$tmp/rules.yml"
cat > "$tmp/test.yml" <<'Y'
rule_files: [rules.yml]
evaluation_interval: 1m
tests:
  - interval: 1m
    input_series:
      - { series: 'up{job="apiserver",instance="a"}', values: '1x30' }
      - { series: 'apiserver_requested_deprecated_apis{instance="a",group="x.k8s.io",version="v1beta1",resource="things",removed_release="1.99"}', values: '1x30' }
      - { series: 'apiserver_requested_deprecated_apis{instance="a",group="",version="v1",resource="endpoints",removed_release=""}', values: '1x30' }
    alert_rule_test:
      - eval_time: 20m
        alertname: RemovedApiInUse
        exp_alerts:
          - exp_labels: { severity: warning, group: x.k8s.io, version: v1beta1, resource: things, removed_release: "1.99" }
            exp_annotations:
              summary: "Something calls an API that Kubernetes 1.99 removes"
              description: "things in x.k8s.io/v1beta1 was called since the API server started. Update that app before you upgrade the cluster."
  # an old failure, when Prometheus is new: no alert. A webhook that failed before Prometheus started is not news
  - interval: 1m
    input_series:
      - { series: 'up{job="apiserver",instance="a"}', values: '1x30' }
      - { series: 'apiserver_admission_webhook_rejection_count{instance="a",name="old",type="validating",error_type="calling_webhook_error"}', values: '50x30' }
    alert_rule_test: [{ eval_time: 3m, alertname: WebhookBlocksRequests }, { eval_time: 12m, alertname: WebhookBlocksRequests }]
  # a counter that begins with its first three failures and never grows again
  - interval: 1m
    input_series:
      - { series: 'up{job="apiserver",instance="a"}', values: '1x40' }
      - { series: 'apiserver_admission_webhook_fail_open_count{instance="a",name="new",type="validating"}', values: '_x15 3x24' }
    promql_expr_test:
      - { expr: 'count(ALERTS{alertname="WebhookSkipped",alertstate="firing"})', eval_time: 18m, exp_samples: [{ labels: '{}', value: 1 }] }
      - { expr: 'count(ALERTS{alertname="WebhookSkipped",alertstate="firing"})', eval_time: 35m, exp_samples: [] }
Y
prom="$(grep -o 'ghcr.io/quenchworks/images/prometheus@sha256:[0-9a-f]*' "$chart/Chart.yaml")"
chmod 644 "$tmp"/*
docker run --rm -v "$tmp:/w:ro" --entrypoint promtool "$prom" test rules /w/test.yml || fail "the rule test failed"

helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" --as system:serviceaccount:default:api-health-prometheus 2>/dev/null || true; }
[ "$(can get /metrics)$(can list endpointslices.discovery.k8s.io)" = yesyes ] || fail "cannot read the API server"
[ "$(can list secrets -A)$(can list secrets)$(can list pods -n kube-system)$(can get /logs)" = nononono ] || fail "the stack may do more than it needs"

# a policy that says no on purpose
helm dependency build quench/kyverno >/dev/null
helm install kyverno quench/kyverno -n kyverno --create-namespace -f quench/kyverno/ci/default-values.yaml --wait --timeout 10m >/dev/null
kubectl create namespace strict >/dev/null
policy() { kubectl apply -f - <<'Y'
apiVersion: policies.kyverno.io/v1
kind: ValidatingPolicy
metadata: { name: strict }
spec:
  validationActions: [Deny]
  matchConstraints:
    namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: strict } }
    resourceRules: [{ apiGroups: [""], apiVersions: [v1], operations: [CREATE], resources: [configmaps] }]
  validations: [{ expression: "false", message: "not here" }]
Y
}
for i in $(seq 30); do policy >/dev/null 2>&1 && break; [ "$i" -lt 30 ] || { policy; fail "no policy"; }; sleep 3; done
for i in $(seq 60); do out="$(kubectl -n strict create configmap "no$i" 2>&1 || true)"; case "$out" in *"not here"*) break ;; esac; [ "$i" -lt 60 ] || fail "the policy does not refuse: $out"; sleep 2; done
for i in $(seq 5); do kubectl -n strict create configmap "again$i" >/dev/null 2>&1 && fail "the policy let a request through"; done

# blocked: its Service does not exist. skipped: its Service never answers, which also makes the API slow
kubectl create namespace hooks >/dev/null
hook() { # name, failurePolicy, timeout
  kubectl create namespace "$1" >/dev/null
  kubectl apply -f - >/dev/null <<Y
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingWebhookConfiguration
metadata: { name: $1 }
webhooks:
  - name: $1.example.com
    clientConfig: { service: { name: $1, namespace: hooks, path: /, port: 443 } }
    rules: [{ apiGroups: [""], apiVersions: [v1], operations: [CREATE], resources: [configmaps] }]
    namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: $1 } }
    failurePolicy: $2
    timeoutSeconds: $3
    sideEffects: None
    admissionReviewVersions: [v1]
Y
}
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Service
metadata: { name: skipped, namespace: hooks }
spec: { ports: [{ port: 443, targetPort: 443 }] }
---
apiVersion: discovery.k8s.io/v1
kind: EndpointSlice
metadata: { name: skipped, namespace: hooks, labels: { kubernetes.io/service-name: skipped } }
addressType: IPv4
ports: [{ port: 443, name: "" }]
endpoints: [{ addresses: [192.0.2.1] }]
---
apiVersion: apiregistration.k8s.io/v1
kind: APIService
metadata: { name: v1.gone.example.com }
spec: { group: gone.example.com, version: v1, groupPriorityMinimum: 100, versionPriority: 100, insecureSkipTLSVerify: true, service: { name: gone, namespace: hooks } }
Y
hook blocked Fail 2; hook skipped Ignore 4

kubectl proxy --port 18001 >/dev/null 2>&1 & p0=$!
kubectl port-forward svc/api-health-alertmanager 19094:9093 >/dev/null 2>&1 & p1=$!
kubectl port-forward svc/rtest-grafana 13001:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & p2=$!
load() { # what a busy deploy pipeline does: 4 blocked requests and 4 skipped webhooks every second
  while :; do
    for ns in blocked skipped; do for _ in 1 2 3 4; do
      curl -s -m 10 -o /dev/null -H 'Content-Type: application/json' -d '{"metadata":{"generateName":"c-"}}' "http://127.0.0.1:18001/api/v1/namespaces/$ns/configmaps?dryRun=All" &
    done; done; sleep 1
  done
}
load & p3=$!
trap 'kill $p0 $p1 $p2 $p3 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13001/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19094/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.name//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5; done
  echo "expected: $2"; echo "got: $got"
  q '100 * sum(rate(apiserver_request_total{code=~"5.."}[10m])) / sum(rate(apiserver_request_total[10m]))' | jq -c '.data.result'
  q 'histogram_quantile(0.99, sum by (le) (rate(apiserver_request_duration_seconds_bucket[10m])))' | jq -c '.data.result'
  q '{__name__=~"apiserver_admission_webhook_(rejection|fail_open)_count"}' | jq -c '.data.result[]|[.metric.name,.metric.error_type,.value[1]]'; return 1
}
all="$(printf '%s\n' ApiErrors/- ApiExtensionDown/v1.gone.example.com ApiSlow/- WebhookBlocksRequests/blocked.example.com WebhookSkipped/skipped.example.com)"
want 1500 "$all" || fail "the wrong alerts are active"
refused="$(q 'sum(apiserver_admission_webhook_rejection_count{error_type="no_error"})' | jq -r '.data.result[0].value[1]//"0"')"
[ "$refused" -ge 5 ] || fail "the refusals of the policy are not counted: $refused"

n=0
while IFS= read -r e; do
  q "$e" > "$tmp/q.json"; [ "$(jq '.data.result|length' "$tmp/q.json")" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13001/api/dashboards/uid/api | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 14 ] || fail "$n dashboard queries, expected 14"
echo "$n dashboard queries have data"

kill $p3; kubectl delete validatingwebhookconfiguration blocked skipped >/dev/null; kubectl delete apiservice v1.gone.example.com >/dev/null
want 1500 "" || fail "the alerts did not end"

before="$(kubectl get pod api-health-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set-json alerts.slowSeconds=0.001 --wait --timeout 10m >/dev/null
want 1200 "ApiSlow/-" || fail "the new limit has no effect"
[ "$(kubectl get pod api-health-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
if kubectl logs api-health-prometheus-0 | grep -iE "forbidden|level=error"; then fail "Prometheus reports an error"; fi
echo "api-health-stack gate passed"
