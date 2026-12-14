#!/usr/bin/env bash
# gateway-api-stack install gate. Installs the umbrella as one release into the current kind
# cluster, creates what the README tells users to create after install (a self-signed
# ClusterIssuer, a GatewayClass, an HTTPS Gateway, an HTTPRoute), and passes only when:
#   - every image is a QuenchWorks build,
#   - Envoy Gateway accepts the GatewayClass and programs the Gateway on the QuenchWorks Envoy image,
#   - cert-manager issues the listener's certificate from the Gateway annotation alone,
#   - Envoy serves the route over HTTPS with exactly that certificate,
#   - ExternalDNS creates the HTTPRoute's hostname in its zone.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=gateway host=app.example.test

helm dependency build quench/gateway-api-stack >/dev/null
# kind has no DNS provider: the in-memory provider with one zone stands in for it
helm install gw quench/gateway-api-stack -n "$ns" --create-namespace \
  --set 'external-dns.inmemoryZones={example.test}' --set external-dns.logLevel=debug --wait --timeout 10m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

# the Envoy image the stack pins; a GatewayClass parametersRef replaces the chart's default
# EnvoyProxy wholesale, so it is repeated in the ClusterIP EnvoyProxy (kind has no LoadBalancer)
proxy_image="$(helm get values gw -n "$ns" -a -o json | jq -er '."envoy-gateway".envoyProxy.image|.repository+"@"+.digest')"

kubectl apply -f - <<EOF
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: selfsigned }
spec: { selfSigned: {} }
---
apiVersion: gateway.envoyproxy.io/v1alpha1
kind: EnvoyProxy
metadata: { name: clusterip, namespace: default }
spec:
  provider:
    type: Kubernetes
    kubernetes:
      envoyService: { type: ClusterIP }
      envoyDeployment:
        container:
          image: ${proxy_image}
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata: { name: eg }
spec:
  controllerName: gateway.envoyproxy.io/gatewayclass-controller
  parametersRef: { group: gateway.envoyproxy.io, kind: EnvoyProxy, name: clusterip, namespace: default }
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: web
  namespace: default
  annotations: { cert-manager.io/cluster-issuer: selfsigned }
spec:
  gatewayClassName: eg
  listeners:
    - name: https
      protocol: HTTPS
      port: 443
      hostname: ${host}
      tls:
        mode: Terminate
        certificateRefs: [{ kind: Secret, name: web-tls }]
---
apiVersion: gateway.envoyproxy.io/v1alpha1
kind: HTTPRouteFilter
metadata: { name: hello, namespace: default }
spec:
  directResponse:
    contentType: text/plain
    statusCode: 200
    body: { type: Inline, inline: "quenchworks-gateway-api-stack-ok" }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: hello, namespace: default }
spec:
  parentRefs: [{ name: web }]
  hostnames: [${host}]
  rules:
    - matches: [{ path: { type: PathPrefix, value: / } }]
      filters:
        - type: ExtensionRef
          extensionRef: { group: gateway.envoyproxy.io, kind: HTTPRouteFilter, name: hello }
EOF

kubectl wait --for=condition=Accepted --timeout=120s gatewayclass/eg
# 1. cert-manager made a Certificate from the Gateway annotation and issued it
for _ in $(seq 1 60); do kubectl get certificate web-tls >/dev/null 2>&1 && break; sleep 3; done
kubectl wait --for=condition=Ready --timeout=180s certificate/web-tls
kubectl wait --for=condition=Programmed --timeout=300s gateway/web

# 2. the Envoy fleet runs the QuenchWorks image
sel=gateway.envoyproxy.io/owning-gateway-name=web
for _ in $(seq 1 60); do [ -n "$(kubectl get pod -A -l "$sel" -o name 2>/dev/null)" ] && break; sleep 5; done
kubectl wait --for=condition=Ready --timeout=300s pod -A -l "$sel"
got="$(kubectl get pod -A -l "$sel" -o jsonpath='{.items[0].spec.containers[?(@.name=="envoy")].image}')"
[ "$got" = "$proxy_image" ] || { echo "envoy runs $got, want $proxy_image"; exit 1; }

# 3. HTTPS through Envoy, served with the certificate cert-manager issued
svc="$(kubectl get svc -A -l "$sel" -o jsonpath='{.items[0].metadata.namespace}/{.items[0].metadata.name}')"
kubectl -n "${svc%/*}" port-forward "svc/${svc#*/}" 8443:443 >/tmp/pf-gw.log 2>&1 &
pf=$!; trap 'kill $pf 2>/dev/null || true' EXIT; sleep 5
body="$(curl -fsSk --retry 10 --retry-delay 3 --retry-all-errors --resolve "$host:8443:127.0.0.1" "https://$host:8443/")"
[ "$body" = quenchworks-gateway-api-stack-ok ] || { echo "unexpected body: $body"; exit 1; }
want="$(kubectl get secret web-tls -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -fingerprint -sha256)"
served="$(openssl s_client -connect 127.0.0.1:8443 -servername "$host" </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256)"
echo "issued: $want"; echo "served: $served"
[ -n "$want" ] && [ "$want" = "$served" ] || { echo "Envoy does not serve the certificate cert-manager issued"; exit 1; }

# 4. ExternalDNS created the route's hostname in its zone
ok=""
for _ in $(seq 1 40); do
  logs="$(kubectl -n "$ns" logs deploy/gw-external-dns --tail=400 2>&1 || true)"
  grep -q "CREATE.*$host\|$host.*CREATE\|Desired change: CREATE $host" <<<"$logs" && { ok=1; break; }
  sleep 5
done
[ -n "$ok" ] || { echo "ExternalDNS never created $host; last log lines:"; tail -30 <<<"$logs"; exit 1; }
grep -m2 "$host" <<<"$logs"

echo "gateway-api-stack: Gateway programmed on the QuenchWorks Envoy, certificate issued by cert-manager and served by Envoy, ExternalDNS created $host: ok"
