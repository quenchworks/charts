#!/usr/bin/env bash
# slo-stack gate. test-slo-rules.sh first checks the alerts against simulated weeks. Then, on the current kind cluster, with
# three services that count their own requests, it passes when:
#   - every image is a QuenchWorks build, and the stack may list Pods but nothing else,
#   - the failing and the slowly failing service raise exactly their alerts, the good one none, and a missing one is noticed,
#   - every dashboard query has data,
#   - a query with a mistake is noticed and the old objectives stay, and a corrected one takes effect without a restart,
#   - scrapeConfigs and ruleGroups work.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/slo-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

echo "--- the rules, against simulated weeks"
[ -d "$chart/charts" ] || helm dependency build "$chart" >/dev/null
bash scripts/test-slo-rules.sh

echo "--- three services"
kubectl create namespace shop >/dev/null
service() { # name, failed requests of 100
  kubectl apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: Deployment
metadata: { name: $1, namespace: shop }
spec:
  selector: { matchLabels: { app: $1 } }
  template:
    metadata:
      labels: { app: $1 }
      annotations: { prometheus.io/scrape: "true", prometheus.io/port: "8080", prometheus.io/path: /count.txt }
    spec:
      containers:
        - name: app
          image: "$BB"
          command: [/bin/sh, -c]
          args:
            - |
              busybox httpd -p 8080 -h /www
              n=0
              while :; do
                n=\$((n+1))
                printf '# TYPE requests_total counter\nrequests_total{code="200"} %s\nrequests_total{code="500"} %s\n' \$((n*(100-$2))) \$((n*$2)) > /www/new
                mv /www/new /www/count.txt
                sleep 1
              done
          ports: [{ containerPort: 8080 }]
          volumeMounts: [{ name: www, mountPath: /www }]
      volumes: [{ name: www, emptyDir: {} }]
Y
}
service good 0; service bad 50; service slow 4
kubectl -n shop wait deployment --all --for=condition=Available --timeout=180s >/dev/null

echo "--- the stack"
objective() { printf '{"name":"%s","percent":99,"failed":"rate(requests_total{app=\\"%s\\",code=\\"500\\"}[5m])","all":"rate(requests_total{app=\\"%s\\"}[5m])"}' "$1" "$1" "$1"; }
all="$(objective good),$(objective bad),$(objective slow),$(objective gone)"
helm install rtest "$chart" --set-json "objectives=[$all]" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:slo-prometheus 2>/dev/null || true; }
[ "$(can list pods)" = yes ] || fail "cannot find the services"
[ "$(can list secrets)$(can list configmaps)$(can delete pods)$(can create pods --subresource=exec)" = nononono ] || fail "the stack may do more than list Pods"

kubectl port-forward svc/slo-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() {
  curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true&inhibited=false' \
    | jq -r '.[].labels|.alertname+"/"+(.slo//"-")' | LC_ALL=C sort -u
}
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got="" exp; shift; exp="$(printf '%s\n' "$@" | LC_ALL=C sort -u)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$exp" ] && { echo "alerts: $(tr '\n' ' ' <<<"$got")"; return 0; }; sleep 5
  done
  echo "expected: $exp"; echo "got: $got"
  q '{__name__=~"slo:.*"}' | jq -r '.data.result[]|"\(.metric.__name__) \(.metric.slo) \(.value[1])"' | sort
  q up | jq -c '.data.result[]|[.metric,.value[1]]'
  return 1
}
trouble=(BudgetBurnsFast/bad BudgetBurnsSlowly/slow ObjectiveHasNoData/gone)
want 2400 "${trouble[@]}" || fail "the wrong alerts are active"
[ "$(q 'round(slo:burn:1h{slo="slow"})' | jq -r '.data.result[0].value[1]')" = 4 ] || fail "4 of 100 with an objective of 99% is a burn rate of 4"

n=0
while IFS= read -r e; do
  e="${e//\$slo/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/slo | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 11 ] || fail "$n dashboard queries, expected 11"
echo "$n dashboard queries have data"

echo "--- a query with a mistake"
before="$(kubectl get pod slo-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" --set-json "objectives=[$all,{\"name\":\"wrong\",\"percent\":99,\"failed\":\"rate(oops[5m]\",\"all\":\"rate(oops[5m])\"}]" --wait --timeout 10m >/dev/null
want 900 "${trouble[@]}" ConfigRefused/- || fail "the mistake was not noticed"

echo "--- corrected, with one more scrape job and rule"
helm upgrade rtest "$chart" --set-json "objectives=[$all]" --set-json 'scrapeConfigs=[{"job_name":"more","static_configs":[{"targets":["slo-alertmanager:9093"]}]}]' \
  --set-json 'ruleGroups=[{"name":"mine","rules":[{"alert":"Mine","expr":"up{job=\"more\"} == 1"}]}]' --wait --timeout 10m >/dev/null
want 900 "${trouble[@]}" Mine/- || fail "the wrong alerts are active"
[ "$(kubectl get pod slo-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
echo "slo-stack gate passed"
