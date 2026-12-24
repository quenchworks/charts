#!/usr/bin/env bash
# cronjob-stack gate, on the current kind cluster, with five real CronJobs. Passes when:
#   - every image is a QuenchWorks build, and the stack may read CronJobs and Jobs but not Pods or Secrets,
#   - a failing, a hanging and a suspended CronJob each raise their alert in Alertmanager; a good and a muted one do not,
#   - the dashboard is in Grafana and its queries work,
#   - after an upgrade and a repair, the alerts of the repaired and of the suspended CronJob end without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/cronjob-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

can() { kubectl auth can-i "$1" "$2" -A --as "system:serviceaccount:default:cronjob-kube-state-metrics" 2>/dev/null || true; }
[ "$(can list cronjobs.batch)$(can list jobs.batch)" = yesyes ] || fail "cannot read CronJobs and Jobs"
[ "$(can list pods)$(can list secrets)$(can delete jobs.batch)" = nonono ] || fail "the stack may do more than read CronJobs and Jobs"

kubectl create namespace work >/dev/null
job() { # name, command, suspend, label value
  kubectl apply -f - >/dev/null <<Y
apiVersion: batch/v1
kind: CronJob
metadata: { name: $1, namespace: work, labels: { cronjob-stack/alerts: "$4" } }
spec:
  schedule: "* * * * *"
  concurrencyPolicy: Forbid
  suspend: $3
  jobTemplate:
    spec:
      backoffLimit: 0
      template:
        spec:
          restartPolicy: Never
          terminationGracePeriodSeconds: 1
          containers: [{ name: c, image: "cgr.dev/chainguard/busybox:latest", command: [sh, -c, "$2"] }]
Y
}
job good "exit 0" false "on"; job bad "exit 1" false "on"; job slow "sleep 3600" false "on"
job asleep "exit 0" true "on"; job muted "exit 1" false "off"

kubectl port-forward svc/cronjob-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.cronjob//"-")' | sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "$got"; return 0; }; sleep 5; done
  echo "expected:"; echo "$2"; echo "got:"; echo "$got"; return 1
}
all="$(printf '%s\n' CronJobFailed/bad CronJobLate/slow CronJobRunsLong/slow CronJobSuspended/asleep)"
want 600 "$all" || fail "the wrong alerts are on"
sleep 90
want 10 "$all" || fail "the alerts did not stay the same: a good or muted CronJob raised one"

pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
gf http://127.0.0.1:13000/api/dashboards/uid/cronjobs > /tmp/dash.json
n=0
while IFS= read -r q; do
  q="${q//\$namespace/.*}"
  r="$(gf -G --data-urlencode "query=$q" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query | jq '.data.result|length')"
  [ "$r" -gt 0 ] || fail "no data for the dashboard query: $q"
  n=$((n+1))
done < <(jq -r '.dashboard.panels[].targets[].expr' /tmp/dash.json)
[ "$n" -ge 10 ] || fail "only $n dashboard queries"
echo "$n dashboard queries have data"

before="$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')"
job bad "exit 0" false "on"
kubectl -n work patch cronjob slow -p '{"spec":{"suspend":true}}' >/dev/null
kubectl -n work delete jobs --all --wait=false >/dev/null
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set alerts.suspendedAfterHours=24 --wait --timeout 10m >/dev/null
# "slow" never had a good run, so it stays failed
want 900 "CronJobFailed/slow" || fail "the alerts did not end"
[ "$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
if kubectl logs deploy/cronjob-kube-state-metrics | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "cronjob-stack gate passed"
