#!/usr/bin/env bash
# Install gate for the coturn chart: packets are really relayed, with coturn's own client and echo peer.
# usage: CHART=quench/coturn [EXTRA="--set ..."] bash scripts/gate-coturn.sh   (kubectl on a throwaway cluster)
set -euo pipefail
CHART="${CHART:-quench/coturn}"; EXTRA="${EXTRA:-}"; V="$CHART/ci/default-values.yaml"; R=rtest N=rtest-coturn
img="$(helm template x "$CHART" -f "$V" $EXTRA | awk '$1 == "image:" { gsub(/"/, "", $2); print $2; exit }')"
up() { helm upgrade --install "$R" "$CHART" -f "$V" $EXTRA --set metrics.enabled=true "$@" --wait --timeout 5m >/dev/null; kubectl rollout status "deployment/$N" --timeout=180s
  # the old Pod answers until it is gone, and kube-proxy needs a moment to forget it
  for _ in $(seq 60); do [ "$(kubectl get pod -l "app.kubernetes.io/instance=$R,app.kubernetes.io/name=coturn" --no-headers | wc -l)" = 1 ] && break; sleep 1; done; sleep 3; }
secret() { kubectl get secret "$N" -o jsonpath='{.data.static-auth-secret}' | base64 -d; }

echo "== install; an echo peer that is also the client"
up
kubectl apply -f - <<Y
apiVersion: v1
kind: Pod
metadata: { name: peer }
spec:
  automountServiceAccountToken: false
  containers:
    - { name: peer, image: "$img", command: ["/usr/bin/turnutils_peer"] }
Y
kubectl wait --for=condition=Ready pod/peer --timeout=120s
peer="$(kubectl get pod peer -o jsonpath='{.status.podIP}')"
# relay <server> <secret> [client options]: 5 packets through the server to the peer; true when all come back
relay() {
  local srv="$1" sec="$2"; shift 2
  timeout 40 kubectl exec peer -- turnutils_uclient -v -c -n 5 -e "$peer" -u gate -W "$sec" "$@" "$srv" >relay.txt 2>&1 || true
  grep 'tot_recv_msgs=5' relay.txt >/dev/null && grep 'Total lost packets 0 ' relay.txt >/dev/null
}
fail() { echo "FAILED: $*"; tail -20 relay.txt || true; kubectl logs "deployment/$N" --tail=40 || true; exit 1; }
svc="$(kubectl get svc "$N" -o jsonpath='{.spec.clusterIP}')"
s="$(secret)"; [ "${#s}" -ge 32 ] || fail "no generated secret"

echo "== a private peer is refused, with a right login too"
if relay "$svc" "$s"; then fail "reached a private peer"; fi
grep 403 relay.txt >/dev/null || fail "no 403 for a private peer"

echo "== the exception lets packets through, over UDP and TCP; a wrong secret does not"
up --set "allowedPeers={$peer}"
[ "$(secret)" = "$s" ] || fail "the upgrade changed the secret"
relay "$svc" "$s" || fail "relay over UDP"
relay "$svc" "$s" -t || fail "relay over TCP"
if relay "$svc" wrong; then fail "a wrong secret was accepted"; fi
if kubectl logs "deployment/$N" | grep -F "$s" >/dev/null; then fail "the secret is in the log"; fi

echo "== metrics are on a Service of their own"
kubectl port-forward "svc/$N-metrics" 19641:9641 >/dev/null 2>&1 & pf=$!; trap 'kill $pf 2>/dev/null || true' EXIT; sleep 4
curl -fsS http://127.0.0.1:19641/metrics >metrics.txt; grep turn_total_traffic metrics.txt | head -2; kill $pf

echo "== TLS, on a node's own network"
up --set "allowedPeers={$peer}" --set tls.enabled=true --set hostNetwork=true --set externalIP=203.0.113.10
node="$(kubectl get pod -l app.kubernetes.io/instance=$R,app.kubernetes.io/name=coturn -o jsonpath='{.items[0].status.hostIP}')"
relay "$node" "$s" || fail "relay on the node's network"
grep 203.0.113.10 relay.txt >/dev/null || kubectl exec peer -- turnutils_uclient -v -c -n 1 -e "$peer" -u gate -W "$s" "$node" 2>&1 | grep 203.0.113.10 || fail "externalIP is not announced"
relay "$node" "$s" -t -S || fail "relay over TLS"
relay "$node" "$s" -S || fail "relay over DTLS"

echo "== uninstall keeps the secret, a new install uses it"
helm uninstall "$R" --wait; up; [ "$(secret)" = "$s" ] || fail "the new install has another secret"
rm -f relay.txt metrics.txt; echo "gate passed"
