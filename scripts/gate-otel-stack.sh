#!/usr/bin/env bash
# otel-stack install gate. Installs the umbrella as one release into the current kind cluster
# and passes only when:
#   - every image is a QuenchWorks build,
#   - a span sent to the collector over OTLP/HTTP is searchable in Jaeger under its service name
#     (proving the collector -> jaeger:4317 wiring the stack adds),
#   - the operator injects an Instrumentation into an annotated pod in another namespace,
#     pointing it at the stack's collector.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=otel

helm dependency build quench/otel-stack >/dev/null
helm install otel quench/otel-stack -n "$ns" --create-namespace --wait --timeout 10m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
kubectl -n "$ns" port-forward svc/otel-collector 4318:4318 >/tmp/pf-col.log 2>&1 & pids+=($!)
kubectl -n "$ns" port-forward svc/jaeger 16686:16686 >/tmp/pf-jaeger.log 2>&1 & pids+=($!)
for _ in $(seq 1 30); do curl -s -o /dev/null http://127.0.0.1:4318/ && curl -s -o /dev/null http://127.0.0.1:16686/ && break; sleep 1; done

# 1. a span into the collector comes out of Jaeger
now="$(date +%s)"
span='{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"quench-stack-gate"}}]},
 "scopeSpans":[{"spans":[{"traceId":"5b8efff798038103d269b633813fc60d","spanId":"eee19b7ec3c1b175",
 "name":"stack-gate-span","kind":1,"startTimeUnixNano":"'"${now}"'000000000","endTimeUnixNano":"'"$((now + 1))"'000000000"}]}]}]}'
code="$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' --data "$span" http://127.0.0.1:4318/v1/traces)"
[ "$code" = 200 ] || { echo "collector answered $code"; exit 1; }
found=""
for _ in $(seq 1 30); do
  # Jaeger v2 serves its query API under /api/v3 (the legacy /api/traces path answers 404)
  traces="$(curl -s "http://127.0.0.1:16686/api/v3/traces?query.service_name=quench-stack-gate&query.start_time_min=$(date -u -d @$((now - 600)) +%FT%TZ)&query.start_time_max=$(date -u -d @$((now + 600)) +%FT%TZ)" || true)"
  case "$traces" in *stack-gate-span*) found=1; break ;; esac
  sleep 2
done
[ -n "$found" ] || { echo "span never reached Jaeger; services: $(curl -s http://127.0.0.1:16686/api/v3/services)"; kubectl -n "$ns" logs deploy/otel-collector --tail=40; exit 1; }
echo "jaeger has stack-gate-span for service quench-stack-gate"

# 2. the operator injects an Instrumentation into an annotated pod elsewhere
kubectl create namespace app
kubectl apply -f - <<EOF
apiVersion: opentelemetry.io/v1alpha1
kind: Instrumentation
metadata: { name: default, namespace: app }
spec:
  exporter: { endpoint: "http://otel-collector.${ns}:4318" }
EOF
pod='{"apiVersion":"v1","kind":"Pod","metadata":{"name":"probe","namespace":"app","annotations":{"instrumentation.opentelemetry.io/inject-sdk":"true"}},"spec":{"containers":[{"name":"app","image":"ghcr.io/quenchworks/images/busybox:1.38.0","command":["busybox","sleep","3600"]}]}}'
env=""
# the pod webhook fails open (podMutationFailurePolicy Ignore): retry until the operator serves it
for _ in $(seq 1 20); do
  kubectl apply -f - <<<"$pod" >/dev/null
  env="$(kubectl -n app get pod probe -o jsonpath='{range .spec.containers[0].env[*]}{.name}={.value}{"\n"}{end}')"
  grep -q "^OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.${ns}:4318$" <<<"$env" && break
  kubectl -n app delete pod probe --wait=true >/dev/null; env=""; sleep 3
done
[ -n "$env" ] || { echo "operator never injected the Instrumentation"; kubectl -n "$ns" logs deploy/otel-opentelemetry-operator --tail=40; exit 1; }
grep -E '^OTEL_(SERVICE_NAME|EXPORTER_OTLP_ENDPOINT)=' <<<"$env"

echo "otel-stack: span collector -> Jaeger searchable, operator injected the Instrumentation pointing at the stack collector: ok"
