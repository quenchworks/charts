#!/usr/bin/env bash
# Istio sidecar gate, run by the istiod and istio-cni release workflows on the current kind cluster.
# Upgrades a running istiod to sidecarInjection.enabled, then passes only when a labelled namespace's
# pods get our proxy without NET_ADMIN or root, and the server's own sidecar counts the client's
# request as mutual TLS under the client's identity.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac

ns=istio-system
for c in istiod istio-cni; do helm dependency build "quench/$c" >/dev/null; done
# off first: istiod reads the injector ConfigMap only at startup, so turning it on must restart it
helm install istiod quench/istiod -n "$ns" --create-namespace --set fullnameOverride=istiod --wait --timeout 5m
helm install istio-cni quench/istio-cni -n "$ns" -f quench/istio-cni/ci/default-values.yaml --wait --timeout 5m
helm upgrade istiod quench/istiod -n "$ns" --set fullnameOverride=istiod --set sidecarInjection.enabled=true --wait --timeout 5m
kubectl -n "$ns" rollout status deploy/istiod --timeout=180s
ca=""
for i in $(seq 1 30); do
  ca="$(kubectl get mutatingwebhookconfiguration istio-sidecar-injector -o jsonpath='{.webhooks[*].clientConfig.caBundle}')"
  [ "$(wc -w <<<"$ca")" = 2 ] && break
  sleep 2
done
[ "$(wc -w <<<"$ca")" = 2 ] || { echo "istiod did not write its CA into both webhook entries"; exit 1; }

# the README's mesh configuration: without a metrics provider the proxies count no requests
kubectl -n "$ns" create configmap istio --from-literal=mesh='defaultProviders: {metrics: [prometheus]}'

nginx=ghcr.io/quenchworks/images/nginx:1.28.3 busybox=ghcr.io/quenchworks/images/busybox:1.38.0
kubectl create namespace side
kubectl label namespace side istio-injection=enabled
kubectl -n side create serviceaccount client
kubectl -n side run server --image="$nginx" --port=8080
kubectl -n side expose pod server --port=80 --target-port=8080 --name=server
kubectl -n side run client --image="$busybox" --overrides='{"spec":{"serviceAccountName":"client"}}' --command -- sleep 3600
kubectl -n side run plain --image="$busybox" --labels=sidecar.istio.io/inject=false --command -- sleep 3600
# the pod label alone, in a namespace without one
kubectl run labelled --image="$busybox" --labels=sidecar.istio.io/inject=true --command -- sleep 3600
kubectl run unlabelled --image="$busybox" --command -- sleep 3600
kubectl -n side wait --for=condition=Ready pod/server pod/client pod/plain --timeout=240s
kubectl wait --for=condition=Ready pod/labelled pod/unlabelled --timeout=240s

# istio-proxy is an init container with restartPolicy Always (native sidecar) or a plain container
all='{range .spec.initContainers[*]}{.name}={.image}{"\n"}{end}{range .spec.containers[*]}{.name}={.image}{"\n"}{end}'
for p in side/server side/client default/labelled; do
  got="$(kubectl -n "${p%/*}" get pod "${p#*/}" -o jsonpath="$all")"
  grep -q '^istio-proxy=ghcr.io/quenchworks/images/istio-proxyv2@sha256:' <<<"$got" || { echo "$p has no sidecar of ours: $got"; exit 1; }
  spec="$(kubectl -n "${p%/*}" get pod "${p#*/}" -o jsonpath='{.spec}')"
  if grep -Eq 'NET_ADMIN|"runAsUser":0[,}]|"privileged":true' <<<"$spec"; then echo "$p was given root, NET_ADMIN or privileged"; exit 1; fi
done
for p in side/plain default/unlabelled; do
  got="$(kubectl -n "${p%/*}" get pod "${p#*/}" -o jsonpath="$all")"
  if grep -q '^istio-proxy=' <<<"$got"; then echo "$p was injected and should not be"; exit 1; fi
done
echo "Istio injection: namespace and pod labels, opt-out honoured, no root or NET_ADMIN: ok"

metric() { kubectl -n side exec server -c istio-proxy -- pilot-agent request GET stats/prometheus 2>/dev/null | grep '^istio_requests_total' || true; }
id=spiffe://cluster.local/ns/side/sa/client
line=""
for i in $(seq 1 30); do
  body="$(kubectl -n side exec client -c client -- wget -qO- -T 5 http://server.side.svc.cluster.local/ 2>&1 || true)"
  m="$(metric)"
  line="$(grep -F 'reporter="destination"' <<<"$m" | grep -F "source_principal=\"$id\"" | grep -F 'connection_security_policy="mutual_tls"' | grep -F 'response_code="200"' | head -1 || true)"
  grep -qi nginx <<<"$body" && [ -n "$line" ] && break
  line=""; sleep 3
done
[ -n "$line" ] || { echo "client got: $body"; echo "server's proxy counted: $m"; kubectl -n side logs client -c istio-proxy --tail=20; exit 1; }
echo "$line"
# control: the pod without a sidecar is counted too, but not as mutual TLS
kubectl -n side exec plain -- wget -qO- -T 5 http://server.side.svc.cluster.local/ >/dev/null
none=""
for i in $(seq 1 10); do
  none="$(metric | grep -F 'connection_security_policy="none"' | head -1 || true)"
  [ -n "$none" ] && break
  sleep 3
done
[ -n "$none" ] || { echo "the plain pod's request was not seen by the server's proxy"; exit 1; }
logs="$(kubectl -n "$ns" logs deploy/istiod --tail=-1)"
if grep -i forbidden <<<"$logs"; then echo "istiod was denied an API call"; exit 1; fi
echo "Istio sidecars: request carried over mutual TLS as $id, plain client seen as plain: ok"

[ "${1:-}" = crds ] || exit 0
# the CRDs arrive while istiod runs, then two policies must change what the server accepts
helm install istio-crds quench/istio-crds -n "$ns" --wait --timeout 3m
kubectl wait --for=condition=Established crd/peerauthentications.security.istio.io crd/authorizationpolicies.security.istio.io --timeout=60s
kubectl apply -f - <<'YAML'
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata: {name: default, namespace: side}
spec: {mtls: {mode: STRICT}}
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata: {name: no-post, namespace: side}
spec:
  selector: {matchLabels: {run: server}}
  action: DENY
  rules: [{to: [{operation: {methods: [POST]}}]}]
YAML
url=http://server.side.svc.cluster.local/ ok=""
for i in $(seq 1 30); do
  plain="$(kubectl -n side exec plain -- wget -qO- -T 5 "$url" 2>&1 || true)"
  get="$(kubectl -n side exec client -c client -- wget -qO- -T 5 "$url" 2>&1 || true)"
  post="$(kubectl -n side exec client -c client -- wget -S -qO- -T 5 --post-data=x "$url" 2>&1 || true)"
  ! grep -qi 'nginx' <<<"$plain" && grep -qi nginx <<<"$get" && grep -q ' 403 ' <<<"$post" && { ok=1; break; }
  sleep 3
done
[ -n "$ok" ] || { echo "plain client: $plain"; echo "GET: $get"; echo "POST: $post"; exit 1; }
if kubectl -n "$ns" logs deploy/istiod --tail=-1 | grep -i forbidden; then echo "istiod was denied an API call"; exit 1; fi
sz="$(kubectl -n "$ns" get secret -l owner=helm,name=istio-crds -o json | jq '[.items[].data.release|length]|max')"
echo "release Secret: $sz of 1048576 bytes"
[ "$sz" -lt 900000 ] || { echo "the release is close to the 1 MiB limit"; exit 1; }
helm uninstall istio-crds -n "$ns" --wait
kubectl -n side get peerauthentication default
echo "Istio CRDs: STRICT refuses the plain client ($(head -1 <<<"$plain")), POST gets 403, CRDs outlive the release: ok"
