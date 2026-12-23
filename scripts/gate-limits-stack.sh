#!/usr/bin/env bash
# limits-stack gate: one opted-in Deployment per limit runs into it on the current kind cluster, and passes
# only when all three tools have changed the limit they are responsible for, and no other.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/limits-stack
helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m
for w in $(kubectl get deploy,ds -o name); do kubectl rollout status "$w" --timeout=300s; done
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
for t in unthrottle unoom unevict; do grep -q "^ghcr.io/quenchworks/images/$t@sha256:" <<<"$imgs" || { echo "$t is not running: $imgs"; exit 1; }; done

busybox=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
app() { # name, annotation, command, resources
  kubectl apply -f - <<YAML
apiVersion: apps/v1
kind: Deployment
metadata: {name: $1, annotations: {"$2": "true"}}
spec:
  selector: {matchLabels: {app: $1}}
  template:
    metadata: {labels: {app: $1}}
    spec:
      containers:
        - {name: app, image: "$busybox", command: [sh, -c, "$3"], resources: $4}
YAML
}
app burn unthrottle.quench-works.com/remove-cpu-limit 'for i in 1 2; do (while :; do :; done) & done; wait' '{limits: {cpu: 200m, memory: 64Mi}}'
app leak unoom.quench-works.com/raise-memory-limit 'dd if=/dev/zero of=/dev/null bs=70M count=1 && exec sleep 3600' '{requests: {memory: 32Mi}, limits: {memory: 64Mi}}'
app writer unevict.quench-works.com/raise 'dd if=/dev/zero of=/tmp/f bs=1M count=80; exec sleep 3600' '{requests: {ephemeral-storage: 64Mi}, limits: {ephemeral-storage: 64Mi}}'

lim() { kubectl get deploy "$1" -o jsonpath="{.spec.template.spec.containers[0].resources.limits.$2}"; }
end=$((SECONDS + 900))
until [ -z "$(lim burn cpu)" ] && [ "$(lim leak memory)" = 96Mi ] && [ "$(lim writer ephemeral-storage)" != 64Mi ]; do
  [ $SECONDS -lt $end ] || { echo "cpu '$(lim burn cpu)' memory '$(lim leak memory)' storage '$(lim writer ephemeral-storage)'"; kubectl get throttlereports,memoryreports,storagereports -A; exit 1; }
  sleep 10
done
kubectl get throttlereports,memoryreports,storagereports -A
[ "$(lim burn memory)" = 64Mi ] || { echo "burn's memory limit changed too"; exit 1; }
# 96Mi (1.5 times) when the peak is seen before the eviction, 101Mi (peak plus 25%) after it
storage="$(lim writer ephemeral-storage)"
case "$storage" in 96Mi|101Mi) ;; *) echo "unexpected ephemeral-storage limit $storage"; exit 1 ;; esac
kubectl rollout status deploy/writer --timeout=180s
# each operator polls only its own agents
for pair in unthrottle:unoom unoom:unthrottle; do
  if kubectl logs "deploy/rtest-${pair%:*}-operator" --tail=-1 | grep "rtest-${pair#*:}-agent"; then echo "${pair%:*} polls another tool's agent"; exit 1; fi
done
echo "limits-stack: CPU limit removed, memory 64Mi to 96Mi, ephemeral storage 64Mi to $storage: ok"
