#!/usr/bin/env bash
# cilium-stack install gate: runs on a kind cluster started without a CNI and with two nodes.
# The datapath itself is release-cilium's gate; this one proves the stack's wiring. Every image is
# ours, Hubble Relay reaches the Hubble server on BOTH nodes over mTLS and serves their flows, and
# Hubble UI serves its page with its backend connected to the relay.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac

c=quench/cilium-stack
ns=kube-system
helm dependency build "$c" >/dev/null
helm install rtest "$c" -n "$ns" -f "$c/ci/default-values.yaml" --wait --timeout 15m
kubectl wait --for=condition=Ready nodes --all --timeout=300s

imgs="$(kubectl -n "$ns" get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z-]*@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi
for i in cilium cilium-operator hubble-relay hubble-ui hubble-ui-backend; do
  grep -q "^ghcr.io/quenchworks/images/$i@" <<<"$imgs" || { echo "no $i pod in the stack"; exit 1; }
done

# traffic on both nodes for the relay to report: a DNS lookup from a pod pinned to each node
mapfile -t nodes < <(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
[ "${#nodes[@]}" -ge 2 ] || { echo "the gate needs two nodes, found ${#nodes[@]}"; exit 1; }
kubectl -n kube-system rollout status deployment/coredns --timeout=300s
for n in "${nodes[@]}"; do
  kubectl run "dns-$n" --restart=Never --image=ghcr.io/quenchworks/images/busybox:1.38.0 \
    --overrides="{\"spec\":{\"nodeName\":\"$n\"}}" --command -- busybox nslookup kubernetes.default.svc.cluster.local
done
for n in "${nodes[@]}"; do kubectl wait --for=jsonpath='{.status.phase}'=Succeeded "pod/dns-$n" --timeout=180s; done

# the relay: every node connected, and flows from both nodes through it
ap="$(kubectl -n "$ns" get pods -l app.kubernetes.io/instance=rtest,app.kubernetes.io/name=cilium -o name | head -1)"
# the agent runs on the host network, so cluster DNS names do not resolve there: dial the ClusterIP
rip="$(kubectl -n "$ns" get svc hubble-relay -o jsonpath='{.spec.clusterIP}')"
relay() { kubectl -n "$ns" exec "$ap" -c cilium-agent -- hubble "$@" --server "$rip:80"; }
ok=""
for i in $(seq 1 30); do
  st="$(relay status 2>&1 || true)"
  grep -qE "Connected Nodes:[[:space:]]+${#nodes[@]}/${#nodes[@]}" <<<"$st" && { ok=1; break; }
  sleep 10
done
echo "$st"
[ -n "$ok" ] || { echo "Hubble Relay does not reach the Hubble server on every node"; exit 1; }
fl="$(relay observe --last 2000 -o jsonpb)"
for n in "${nodes[@]}"; do
  # Hubble names a node <cluster>/<node>
  grep -qE "\"node_name\":\"([^\"]*/)?$n\"" <<<"$fl" || { echo "no flows from node $n through the relay"; exit 1; }
done
echo "relay: $(wc -l <<<"$fl") flows, from all ${#nodes[@]} nodes"

# the UI: the page is served and its backend talks to the relay
kubectl -n "$ns" rollout status deployment/hubble-ui --timeout=300s
kubectl -n "$ns" port-forward svc/hubble-ui 18081:80 >/dev/null 2>&1 & pf=$!
sleep 4
page="$(curl -fsS --max-time 10 http://127.0.0.1:18081/ || true)"
kill "$pf" 2>/dev/null || true
grep -qi 'hubble' <<<"$page" || { echo "Hubble UI page not served"; exit 1; }
bl="$(kubectl -n "$ns" logs deployment/hubble-ui -c backend --tail=200 2>&1 || true)"
if grep -qiE 'connection refused|failed to connect|transport: Error' <<<"$bl"; then echo "$bl" | tail -20; echo "hubble-ui backend cannot reach the relay"; exit 1; fi
echo "cilium-stack: images ours, relay connected to ${#nodes[@]}/${#nodes[@]} nodes with flows from each, UI served: ok"
