#!/usr/bin/env bash
# monitoring-health-stack gate, on the current kind cluster, with a real case for each alert except TargetsLost.
# Passes when:
#   - every image is a QuenchWorks build, and the stack has no permissions in Kubernetes,
#   - TargetsLost, which needs an hour, passes a promtool test,
#   - a healthy Prometheus and Alertmanager raise no alert, and broken ones beside them raise exactly theirs,
#   - every dashboard query has data,
#   - the heartbeat arrives outside the stack, and stops when the Prometheus of the stack stops,
#   - after the repair the alerts end, and a changed list of servers takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/monitoring-health-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
prom="$(grep -o 'ghcr.io/quenchworks/images/prometheus@sha256:[0-9a-f]*' "$chart/Chart.yaml")"
am="$(grep -o 'ghcr.io/quenchworks/images/alertmanager@sha256:[0-9a-f]*' "$chart/Chart.yaml")"
py=ghcr.io/quenchworks/images/python:3.13
tmp="$(mktemp -d)"; chmod 755 "$tmp"
cat > "$tmp/values.yaml" <<'Y'
watch:
  prometheus: ["good-prom.old:9090", "gone-prom.old:9090", "lost-prom.old:9090", "alone-prom.old:9090", "rules-prom.old:9090", "config-prom.old:9090", "full-prom.old:9090"]
  alertmanager: ["good-am.old:9093", "gone-am.old:9093", "mute-am.old:9093"]
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: nobody
      group_by: [alertname]
      group_wait: 10s
      group_interval: 1m
      routes:
        - matchers: ['alertname = "Watchdog"']
          receiver: heartbeat
          group_wait: 10s
          group_interval: 30s
          repeat_interval: 1m
    receivers:
      - name: nobody
      - name: heartbeat
        webhook_configs: [{ url: "http://outside.old:8080/heartbeat", send_resolved: false }]
Y
helm template x "$chart" -f "$tmp/values.yaml" --show-only templates/config.yaml | python3 -c 'import sys,yaml; print(next(d for d in yaml.safe_load_all(sys.stdin) if d and "rules" in d["metadata"]["name"])["data"]["watch.yml"])' > "$tmp/rules.yml"
cat > "$tmp/test.yml" <<'Y'
rule_files: [rules.yml]
evaluation_interval: 1m
tests:
  - interval: 1m
    input_series:
      - { series: 'prometheus_target_scrape_pool_targets{instance="a",scrape_job="x"}', values: '30x80 5x60' }
      - { series: 'prometheus_target_scrape_pool_targets{instance="a",scrape_job="y"}', values: '10x140' }
      # fewer, but more than half are left
      - { series: 'prometheus_target_scrape_pool_targets{instance="b",scrape_job="x"}', values: '40x80 30x60' }
    promql_expr_test:
      - { expr: 'count by (instance) (ALERTS{alertname="TargetsLost",alertstate="firing"})', eval_time: 79m, exp_samples: [] }
      - { expr: 'count by (instance) (ALERTS{alertname="TargetsLost",alertstate="firing"})', eval_time: 95m, exp_samples: [{ labels: '{instance="a"}', value: 1 }] }
Y
chmod 644 "$tmp"/*
docker run --rm -v "$tmp:/w:ro" --entrypoint promtool "$prom" test rules /w/test.yml || fail "the rule test failed"

# the monitoring that a cluster already has, healthy and broken
kubectl create namespace old >/dev/null
prometheus() { # name, alerting, extra rules, a second container, the data volume
  local rules="${3:-}" side="${4:-}" disk="${5:-}"; [ -n "$disk" ] || disk="{}"
  kubectl apply -f - >/dev/null <<Y
apiVersion: v1
kind: ConfigMap
metadata: { name: $1, namespace: old }
data:
  prometheus.yml: |
    global: { scrape_interval: 10s, evaluation_interval: 10s }
    rule_files: [/etc/p/rules.yml]
    scrape_configs: [{ job_name: self, static_configs: [{ targets: ["localhost:9090"] }] }]
    alerting: { alertmanagers: $2 }
  rules.yml: |
    groups:
      - { name: always, rules: [{ alert: Always, expr: "vector(1)" }] }
$rules
---
apiVersion: v1
kind: Service
metadata: { name: $1, namespace: old }
spec: { selector: { app: $1 }, ports: [{ port: 9090 }] }
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: $1, namespace: old }
spec:
  selector: { matchLabels: { app: $1 } }
  template:
    metadata: { labels: { app: $1 } }
    spec:
      securityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 }
      containers:
        - name: prometheus
          image: $prom
          command: [prometheus, --config.file=/etc/p/prometheus.yml, --storage.tsdb.path=/data, --config.auto-reload]
          readinessProbe: { httpGet: { path: /-/ready, port: 9090 } }
          volumeMounts: [{ name: c, mountPath: /etc/p }, { name: data, mountPath: /data }]
$side
      volumes:
        - { name: c, configMap: { name: $1 } }
        - { name: data, emptyDir: $disk }
Y
}
alertmanager() { # name, address of the receiver
  kubectl apply -f - >/dev/null <<Y
apiVersion: v1
kind: ConfigMap
metadata: { name: $1, namespace: old }
data:
  a.yml: |
    route: { receiver: r, group_wait: 1s, group_interval: 20s, repeat_interval: 1m }
    receivers: [{ name: r, webhook_configs: [{ url: "$2" }] }]
---
apiVersion: v1
kind: Service
metadata: { name: $1, namespace: old }
spec: { selector: { app: $1 }, ports: [{ port: 9093 }] }
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: $1, namespace: old }
spec:
  selector: { matchLabels: { app: $1 } }
  template:
    metadata: { labels: { app: $1 } }
    spec:
      securityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 }
      containers:
        - name: alertmanager
          image: $am
          command: [alertmanager, --config.file=/etc/a/a.yml, --storage.path=/data, --cluster.listen-address=]
          readinessProbe: { httpGet: { path: /-/ready, port: 9093 } }
          volumeMounts: [{ name: c, mountPath: /etc/a }, { name: data, mountPath: /data }]
      volumes: [{ name: c, configMap: { name: $1 } }, { name: data, emptyDir: {} }]
Y
}
kubectl apply -f - >/dev/null <<Y
apiVersion: v1
kind: Service
metadata: { name: outside, namespace: old }
spec: { selector: { app: outside }, ports: [{ port: 8080 }] }
---
apiVersion: v1
kind: Pod
metadata: { name: outside, namespace: old, labels: { app: outside } }
spec:
  containers:
    - name: outside
      image: $py
      command: [python3, -u, -c]
      args:
        - |
          import http.server
          class H(http.server.BaseHTTPRequestHandler):
              def do_POST(self):
                  self.rfile.read(int(self.headers["Content-Length"])); print(self.path, flush=True)
                  self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers()
              def log_message(self, *a): pass
          http.server.ThreadingHTTPServer(("", 8080), H).serve_forever()
Y
to() { echo "[{ static_configs: [{ targets: [$1] }] }]"; }
alertmanager good-am http://outside.old:8080/good
alertmanager gone-am http://outside.old:8080/gone
alertmanager mute-am http://127.0.0.1:9/
prometheus good-prom "$(to '"good-am.old:9093","mute-am.old:9093"')"
prometheus gone-prom "$(to '"good-am.old:9093"')"
prometheus lost-prom "$(to '"nowhere.old:9093"')"
prometheus alone-prom "[]"
prometheus rules-prom "$(to '"good-am.old:9093"')" '      - { name: broken, rules: [{ record: a, expr: "up * on() group_left() (up or label_replace(up, \"y\", \"z\", \"\", \"\"))" }] }'
prometheus config-prom "$(to '"good-am.old:9093"')"
# its disk is full after two minutes: it stores nothing, and its rules fail because their results cannot be stored
prometheus full-prom "$(to '"good-am.old:9093"')" "" "        - name: filler
          image: $py
          command: [python3, -c]
          args:
            - |
              import time
              time.sleep(120)
              f = open('/data/big', 'wb', 0)
              while True:
                  try: f.write(b'x' * 4096)
                  except OSError: time.sleep(0.2)
          volumeMounts: [{ name: data, mountPath: /data }]" '{ medium: Memory, sizeLimit: 48Mi }'
kubectl -n old wait deployment --all --for condition=Available --timeout 10m >/dev/null
kubectl -n old wait pod outside --for condition=Ready --timeout 5m >/dev/null

helm install rtest "$chart" -f "$tmp/values.yaml" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" --as system:serviceaccount:default:monitoring-health-prometheus 2>/dev/null || true; }
[ "$(can list secrets)$(can list pods)$(can get /metrics)" = nonono ] || fail "the stack may do more than it needs"

kubectl port-forward svc/monitoring-health-alertmanager 19095:9093 >/dev/null 2>&1 & p1=$!
kubectl port-forward svc/rtest-grafana 13002:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & p2=$!
trap 'kill $p1 $p2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13002/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19095/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+((.instance//"-")|split(".")[0])' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: $(tr '\n' ' ' <<<"$got")"; return 0; }; sleep 5; done
  echo "expected: $(tr '\n' ' ' <<<"$2")"; echo "got: $(tr '\n' ' ' <<<"$got")"
  q '{__name__=~"up|prometheus_notifications_.*|prometheus_config.*|alertmanager_config.*"}' | jq -c '.data.result[]|[.metric.__name__,.metric.instance,.value[1]]'
  q 'sum by (instance) (rate(prometheus_tsdb_head_samples_appended_total[2m]))' | jq -c '.data.result[]|[.metric.instance,.value[1]]'
  kubectl -n old logs deploy/full-prom -c prometheus --tail 5 || true; return 1
}
want 300 "Watchdog/-
$(printf '%s\n' AlertsLost/alone-prom AlertsLost/lost-prom NotificationsFail/mute-am RulesFail/rules-prom | LC_ALL=C sort)" >/dev/null 2>&1 || true
kubectl -n old scale deployment gone-prom gone-am --replicas 0 >/dev/null
kubectl -n old get configmap config-prom -o json | jq '.data["prometheus.yml"]+="    nonsense: true\n"' | kubectl apply -f - >/dev/null 2>&1
all="$(printf '%s\n' AlertmanagerDown/gone-am AlertsLost/alone-prom AlertsLost/lost-prom ConfigRejected/config-prom NotificationsFail/mute-am PrometheusDown/gone-prom RulesFail/full-prom RulesFail/rules-prom StoresNothing/full-prom Watchdog/- | LC_ALL=C sort)"
want 1800 "$all" || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  q "$e" > "$tmp/q.json"; [ "$(jq '.data.result|length' "$tmp/q.json")" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13002/api/dashboards/uid/watch | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 17 ] || fail "$n dashboard queries, expected 17"
echo "$n dashboard queries have data"

beats() { kubectl -n old logs outside | grep -c '^/heartbeat$' || true; }
b="$(beats)"; [ "$b" -ge 3 ] || fail "only $b heartbeats arrived"
echo "$b heartbeats arrived"

# the repair: the broken servers leave the list, which also has to work without a restart
before="$(kubectl get pod monitoring-health-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" -f "$tmp/values.yaml" --set-json 'watch.prometheus=["good-prom.old:9090"]' --set-json 'watch.alertmanager=["good-am.old:9093"]' --wait --timeout 10m >/dev/null
want 1500 "Watchdog/-" || fail "the alerts did not end"
helm upgrade rtest "$chart" -f "$tmp/values.yaml" --set-json 'watch.prometheus=[]' --set-json 'watch.alertmanager=[]' --wait --timeout 10m >/dev/null
want 1200 "$(printf '%s\n' NothingIsWatched/- Watchdog/-)" || fail "an empty list raises no alert"
[ "$(kubectl get pod monitoring-health-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
# a first alert can come before Alertmanager is up: the steps above prove that alerts arrive
if kubectl logs monitoring-health-prometheus-0 | grep -iE "level=error" | grep -v "Error sending alerts"; then fail "Prometheus reports an error"; fi

# the watcher itself dies: the heartbeat must stop
kubectl scale statefulset monitoring-health-prometheus --replicas 0 >/dev/null
quiet=0; last="$(beats)"
for _ in $(seq 60); do sleep 15; now="$(beats)"; if [ "$now" = "$last" ]; then quiet=$((quiet+15)); else quiet=0; last="$now"; fi; [ "$quiet" -ge 180 ] && break; done
[ "$quiet" -ge 180 ] || fail "the heartbeat goes on without the Prometheus of the stack"
echo "the heartbeat stopped with the stack"
echo "monitoring-health-stack gate passed"
