#!/usr/bin/env bash
# thanos-stack install gate. Installs the umbrella as one release into the current kind cluster and
# passes only when:
#   - every image is a QuenchWorks build,
#   - Prometheus's own series reach Thanos Query through remote-write to receive (they carry
#     the stack's external label and receive's tenant_id label, which only that path adds;
#     query drops the receive_replica label as its dedup label),
#   - Grafana's provisioned Thanos datasource answers the same query through Grafana's proxy.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=metrics rel=ts

helm dependency build quench/thanos-stack >/dev/null
helm install "$rel" quench/thanos-stack -n "$ns" --create-namespace --wait --timeout 10m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
kubectl -n "$ns" port-forward svc/thanos-query 10902:10902 >/tmp/pf-q.log 2>&1 & pids+=($!)
kubectl -n "$ns" port-forward svc/"$rel"-grafana 3000:3000 >/tmp/pf-g.log 2>&1 & pids+=($!)
sleep 5

# 1. up{job="prometheus"} as Thanos Query sees it, labelled by the remote-write path
q='up%7Bjob%3D%22prometheus%22%7D'
res=""
for _ in $(seq 1 40); do
  res="$(curl -s "http://127.0.0.1:10902/api/v1/query?query=$q" || true)"
  grep -q '"prometheus":"thanos-stack"' <<<"$res" && grep -q '"tenant_id"' <<<"$res" && break
  sleep 6
done
grep -q '"prometheus":"thanos-stack"' <<<"$res" && grep -q '"tenant_id"' <<<"$res" \
  || { echo "Prometheus series never reached Thanos Query via receive: $res"; kubectl -n "$ns" logs deploy/"$rel"-prometheus --tail=30 2>/dev/null || true; exit 1; }
echo "thanos query: $(grep -o '"metric":{[^}]*}' <<<"$res" | head -1)"

# 2. the same series through Grafana's Thanos datasource
pw="$(kubectl -n "$ns" get secret "$rel"-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
for _ in $(seq 1 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/api/health)" = 200 ] && break; sleep 3; done
via="$(curl -s -u "admin:$pw" "http://127.0.0.1:3000/api/datasources/proxy/uid/thanos/api/v1/query?query=$q")"
grep -q '"prometheus":"thanos-stack"' <<<"$via" || { echo "Grafana's Thanos datasource did not return the series: $via"; exit 1; }
echo "grafana datasource thanos: same series"

echo "thanos-stack: Prometheus -> remote-write -> Thanos receive -> query -> Grafana datasource: ok"
