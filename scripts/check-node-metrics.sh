#!/usr/bin/env bash
# check-node-metrics.sh <service> <port>: the Prometheus or VictoriaMetrics behind the Service reads container metrics from
# every node, named after the node, and its ServiceAccount (same name) has no right to nodes/proxy.
set -euo pipefail
can() { kubectl auth can-i get nodes "--subresource=$1" --as "system:serviceaccount:default:$2" 2>/dev/null || true; }
[ "$(can proxy "$1")" = no ] || { echo "::error::$1 may use nodes/proxy"; exit 1; }
[ "$(can metrics "$1")" = yes ] || { echo "::error::$1 may not read node metrics"; exit 1; }
kubectl port-forward "svc/$1" "19191:$2" >/dev/null 2>&1 & pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
nodes="$(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | sort)"
got=""
for _ in $(seq 60); do
  got="$(curl -sS -G --data-urlencode 'query=count by (instance) (container_cpu_usage_seconds_total)' http://127.0.0.1:19191/api/v1/query 2>/dev/null | jq -r '.data.result[].metric.instance' 2>/dev/null | sort || true)"
  [ "$got" = "$nodes" ] && { echo "container metrics from: $got"; exit 0; }
  sleep 5
done
echo "::error::nodes: $nodes; container metrics from: ${got:-none}"
curl -sS -G --data-urlencode 'query=up == 0' http://127.0.0.1:19191/api/v1/query || true
exit 1
