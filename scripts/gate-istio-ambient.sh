#!/usr/bin/env bash
# Istio ambient install gate, shared by the istio-cni and ztunnel release workflows.
# Installs istiod (ambient on), istio-cni and ztunnel from this checkout into the current kind
# cluster (separately, or as quench/mesh-stack with `stack` as the first argument), meshes a namespace, and passes only when a client's request to a server succeeds AND
# ztunnel logs that connection over HBONE with SPIFFE identities on both ends (mutual TLS).
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac

ns=istio-system
ver() { awk -F'"' '/^appVersion:/ {print $2; exit}' "quench/$1/Chart.yaml"; }
# one Istio version across the three charts, never mixed inside one gate
v="$(ver istiod)"
for c in istio-cni ztunnel; do
  [ "$(ver "$c")" = "$v" ] || { echo "$c is $(ver "$c"), istiod is $v: the three charts must match"; exit 1; }
done
echo "Istio $v"

# the waypoint half needs the Gateway API types before istiod starts
helm dependency build quench/gateway-api-crds >/dev/null
helm install gateway-api-crds quench/gateway-api-crds --wait --timeout 3m >/dev/null

if [ "${1:-}" = stack ]; then
  # mesh-stack: one install, the ambient wiring comes from the stack's own values
  [ "$(ver mesh-stack)" = "$v" ] || { echo "mesh-stack is $(ver mesh-stack), istiod is $v"; exit 1; }
  helm dependency build quench/mesh-stack >/dev/null
  if [ -n "${MESH_FROM:-}" ]; then
    # upgrade gate: every check below then runs on a mesh that started as the published stack
    helm install mesh oci://ghcr.io/quenchworks/charts/mesh-stack --version "$MESH_FROM" -n "$ns" --create-namespace -f quench/mesh-stack/ci/default-values.yaml --wait --timeout 8m
  fi
  helm upgrade --install mesh quench/mesh-stack -n "$ns" --create-namespace -f quench/mesh-stack/ci/default-values.yaml --wait --timeout 8m
  for w in $(kubectl -n "$ns" get deploy,ds -o name); do kubectl -n "$ns" rollout status "$w" --timeout=300s; done
else
  for c in istiod istio-cni ztunnel; do helm dependency build "quench/$c" >/dev/null; done
  helm install istiod quench/istiod -n "$ns" --create-namespace --set fullnameOverride=istiod --set waypoint.enabled=true --set gateway.enabled=true \
    --set 'extraEnvVars[0].name=PILOT_ENABLE_AMBIENT' --set-string 'extraEnvVars[0].value=true' \
    --set 'extraEnvVars[1].name=CA_TRUSTED_NODE_ACCOUNTS' --set "extraEnvVars[1].value=$ns/ztunnel" \
    --wait --timeout 5m
  helm install istio-cni quench/istio-cni -n "$ns" -f quench/istio-cni/ci/default-values.yaml --wait --timeout 5m
  helm install ztunnel quench/ztunnel -n "$ns" -f quench/ztunnel/ci/default-values.yaml --wait --timeout 5m
fi

imgs="$(kubectl -n "$ns" get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z-]*@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

kubectl create namespace amb
kubectl label namespace amb istio.io/dataplane-mode=ambient
kubectl -n amb run server --image=ghcr.io/quenchworks/images/nginx:1.28.3 --port=8080
kubectl -n amb expose pod server --port=80 --target-port=8080
kubectl -n amb run client --image=ghcr.io/quenchworks/images/busybox:1.38.0 --command -- sleep 3600
kubectl -n amb wait --for=condition=Ready pod/server pod/client --timeout=180s
# istio-cni enrolled both pods into ztunnel
for p in server client; do
  r="$(kubectl -n amb get pod "$p" -o jsonpath='{.metadata.annotations.ambient\.istio\.io/redirection}')"
  echo "$p redirection: $r"
  [ "$r" = enabled ] || { echo "$p was not enrolled in ambient"; exit 1; }
done

ok=""
for i in $(seq 1 20); do
  body="$(kubectl -n amb exec client -- wget -qO- -T 5 http://server.amb.svc.cluster.local/ 2>&1 || true)"
  grep -qi nginx <<<"$body" && { ok=1; break; }
  sleep 3
done
[ -n "$ok" ] || { echo "client could not reach server: $body"; exit 1; }
echo "request answered"

# The connection must show up in ztunnel's access log over HBONE with both identities.
id="spiffe://cluster.local/ns/amb/sa/default"
line=""
for i in $(seq 1 20); do
  logs="$(kubectl -n "$ns" logs ds/ztunnel --tail=-1 2>&1 || true)"
  line="$(grep 'connection complete' <<<"$logs" | grep -F "src.identity=\"$id\"" | grep -F "dst.identity=\"$id\"" | grep -F 'dst.hbone_addr=' | head -1 || true)"
  [ -n "$line" ] && break
  sleep 3
done
grep 'connection complete' <<<"$logs" | tail -4 || true
[ -n "$line" ] || { echo "ztunnel logged no HBONE connection with SPIFFE identities on both ends"; exit 1; }
echo "$line"
echo "Istio ambient: istiod, istio-cni and ztunnel $v, request carried over HBONE mTLS ($id on both ends): ok"

# L7
kubectl apply -f - <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: waypoint
  namespace: amb
  labels: {istio.io/waypoint-for: service}
spec:
  gatewayClassName: istio-waypoint
  listeners:
    - {name: mesh, port: 15008, protocol: HBONE}
---
# GET passes and is marked by the waypoint; any other method has no route, which only an L7 proxy can tell
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: server
  namespace: amb
spec:
  parentRefs:
    - {group: "", kind: Service, name: server, port: 80}
  rules:
    - matches:
        - method: GET
      filters:
        - type: ResponseHeaderModifier
          responseHeaderModifier:
            set:
              - {name: x-gate-waypoint, value: "yes"}
      backendRefs:
        - {name: server, port: 80}
EOF
kubectl -n amb wait --for=condition=Programmed gateway/waypoint --timeout=180s
kubectl -n amb rollout status deploy/waypoint --timeout=180s
want="$(awk '/repository: .*istio-proxyv2/{f=1} f&&/digest:/{gsub(/"/,"",$2); print $2; exit}' quench/istiod/values.yaml)"
got="$(kubectl -n amb get pods -l gateway.networking.k8s.io/gateway-name=waypoint -o jsonpath='{.items[0].spec.containers[0].image}')"
echo "waypoint image: $got"
case "$got" in ghcr.io/quenchworks/images/istio-proxyv2@sha256:*) ;; *) echo "waypoint does not run our image"; exit 1 ;; esac
[ "${1:-}" = stack ] || [ "${got#*@}" = "$want" ] || { echo "expected $want"; exit 1; }
kubectl label namespace amb istio.io/use-waypoint=waypoint
ok=""
for i in $(seq 1 30); do
  get="$(kubectl -n amb exec client -- wget -S -qO- -T 5 http://server.amb.svc.cluster.local/ 2>&1 || true)"
  post="$(kubectl -n amb exec client -- wget -S -qO- -T 5 --post-data=x http://server.amb.svc.cluster.local/ 2>&1 || true)"
  grep -qi 'x-gate-waypoint: yes' <<<"$get" && grep -q ' 404 ' <<<"$post" && ! grep -qi 'x-gate-waypoint' <<<"$post" && { ok=1; break; }
  sleep 3
done
[ -n "$ok" ] || { echo "GET said: $get"; echo "POST said: $post"; exit 1; }
bound="$(kubectl -n amb get svc server -o jsonpath='{.status.conditions[?(@.type=="istio.io/WaypointBound")].status}')"
[ "$bound" = True ] || { echo "istiod did not report the Service as bound to its waypoint (got '$bound')"; exit 1; }
echo "Istio waypoint: GET routed and marked by the waypoint, POST refused with 404: ok"

# Ingress: a client outside the mesh comes in through a Gateway of class istio, over HTTP and HTTPS
kubectl create namespace edge
host=edge-istio.edge.svc.cluster.local
tmp="$(mktemp -d)"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=$host" -addext "subjectAltName=DNS:$host" \
  -keyout "$tmp/tls.key" -out "$tmp/tls.crt" 2>/dev/null
kubectl -n edge create secret tls edge-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key"
kubectl apply -f - <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: edge
  namespace: edge
  # kind has no load balancer
  annotations: {networking.istio.io/service-type: ClusterIP}
spec:
  gatewayClassName: istio
  listeners:
    - {name: http, port: 80, protocol: HTTP, allowedRoutes: {namespaces: {from: All}}}
    - name: https
      port: 443
      protocol: HTTPS
      tls: {certificateRefs: [{name: edge-tls}]}
      allowedRoutes: {namespaces: {from: All}}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: edge
  namespace: amb
spec:
  parentRefs: [{name: edge, namespace: edge}]
  hostnames: ["$host"]
  rules:
    - backendRefs: [{name: server, port: 80}]
EOF
kubectl -n edge wait --for=condition=Programmed gateway/edge --timeout=180s
kubectl -n edge rollout status deploy/edge-istio --timeout=180s
got="$(kubectl -n edge get pods -l gateway.networking.k8s.io/gateway-name=edge -o jsonpath='{.items[0].spec.containers[0].image}')"
echo "gateway image: $got"
case "$got" in ghcr.io/quenchworks/images/istio-proxyv2@sha256:*) ;; *) echo "gateway does not run our image"; exit 1 ;; esac
kubectl run outside --image=ghcr.io/quenchworks/images/busybox:1.38.0 --command -- sleep 3600
kubectl wait --for=condition=Ready pod/outside --timeout=120s
ok=""
for i in $(seq 1 30); do
  in="$(kubectl exec outside -- wget -qO- -T 5 "http://$host/" 2>&1 || true)"
  other="$(kubectl exec outside -- wget -S -qO- -T 5 http://edge-istio.edge/ 2>&1 || true)"
  grep -qi nginx <<<"$in" && grep -q ' 404 ' <<<"$other" && { ok=1; break; }
  sleep 3
done
[ -n "$ok" ] || { echo "routed host said: $in"; echo "unknown host said: $other"; exit 1; }
kubectl -n edge port-forward svc/edge-istio 18543:443 >"$tmp/pf.log" 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
tls=""
for i in $(seq 1 15); do
  tls="$(curl -sS -m 5 --cacert "$tmp/tls.crt" --resolve "$host:18543:127.0.0.1" "https://$host:18543/" 2>&1 || true)"
  grep -qi nginx <<<"$tls" && break
  sleep 2
done
grep -qi nginx <<<"$tls" || { echo "HTTPS said: $tls"; cat "$tmp/pf.log"; exit 1; }
# the hop from the gateway to the pod is mesh mTLS under the gateway's own identity
# ztunnel logs a connection when it closes and Envoy keeps its own open, so stop the gateway first
kill $pf 2>/dev/null || true
kubectl -n edge delete gateway edge --wait
kubectl -n edge wait --for=delete pod -l gateway.networking.k8s.io/gateway-name=edge --timeout=120s
gid="spiffe://cluster.local/ns/edge/sa/edge-istio"
line=""
for i in $(seq 1 20); do
  logs="$(kubectl -n "$ns" logs ds/ztunnel --tail=-1 2>&1 || true)"
  line="$(grep 'connection complete' <<<"$logs" | grep -F "src.identity=\"$gid\"" | grep -F "dst.identity=\"$id\"" | head -1 || true)"
  [ -n "$line" ] && break
  sleep 3
done
[ -n "$line" ] || { echo "no mesh connection from the gateway's identity"; grep 'connection complete' <<<"$logs" | tail -4; exit 1; }
echo "$line"
echo "Istio gateway: HTTP and HTTPS from outside the mesh reach the pod as $gid, unknown host gets 404: ok"

logs="$(kubectl -n "$ns" logs deploy/istiod --tail=-1)"
if grep -i forbidden <<<"$logs"; then echo "istiod was denied an API call"; exit 1; fi
echo "istiod was denied nothing: ok"
