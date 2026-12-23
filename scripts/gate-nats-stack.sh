#!/usr/bin/env bash
# nats-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - a Stream and a Consumer resource become real ones on the server,
#   - a message published to the stream is still there after a server restart,
#   - the exporter, reading the server through its NetworkPolicy, reports the stream.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/nats-stack busybox=ghcr.io/quenchworks/images/busybox:1.38.0
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

kubectl apply -f - <<'EOF'
apiVersion: jetstream.nats.io/v1beta2
kind: Stream
metadata: { name: orders }
spec: { name: orders, subjects: ["orders.>"], storage: file }
---
apiVersion: jetstream.nats.io/v1beta2
kind: Consumer
metadata: { name: orders-worker }
spec: { streamName: orders, durableName: orders-worker, ackPolicy: explicit }
EOF
kubectl wait --for=condition=Ready stream/orders consumer/orders-worker --timeout=180s

kubectl run client --image="$busybox" --restart=Never --command -- busybox sleep 3600
kubectl wait --for=condition=Ready pod/client --timeout=120s
# ask <subject> <payload>: one request over the NATS text protocol, prints everything the server sent
ask() {
  kubectl exec client -- busybox sh -c '
    { printf "CONNECT {\"verbose\":false}\r\nSUB _INBOX.gate 1\r\nPUB %s _INBOX.gate %d\r\n%s\r\n" "$1" "${#2}" "$2"; sleep 3; } | busybox nc nats 4222' _ "$1" "$2"
}
out="$(ask orders.new 'order 4711')"
grep -q '"stream":"orders"' <<<"$out" && grep -Eq '"seq": ?1\b' <<<"$out" || fail "publish was not stored: $out"

kubectl delete pod nats-0 --wait
kubectl rollout status statefulset/nats --timeout=180s
want="$(printf 'order 4711' | base64)"
out=""
for _ in $(seq 20); do
  out="$(ask '$JS.API.STREAM.MSG.GET.orders' '{"seq":1}' || true)"
  grep -qF "$want" <<<"$out" && break
  sleep 3
done
grep -qF "$want" <<<"$out" || fail "the message did not survive a restart: $out"
echo "ok: a message in the stream survived a server restart"

m=""
for _ in $(seq 30); do
  m="$(kubectl get --raw /api/v1/namespaces/default/services/rtest-prometheus-nats-exporter:7777/proxy/metrics 2>&1 || true)"
  grep -Eq '^jetstream_stream_total_messages\{[^}]*stream_name="orders"[^}]*\} 1$' <<<"$m" && break
  sleep 4
done
grep -E '^jetstream_stream_total_messages\{[^}]*stream_name="orders"[^}]*\} 1$' <<<"$m" || { grep -E '^(jetstream|gnatsd_up|nats_up)' <<<"$m" | head -20; fail "the exporter does not report the stream"; }
grep -Eq '^jetstream_consumer_[a-z_]+\{[^}]*consumer_name="orders-worker"' <<<"$m" || fail "the exporter does not report the consumer"
echo "nats-stack: stream and consumer from resources, message kept over a restart, metrics served: ok"
