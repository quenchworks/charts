# Quenchworks mesh-stack

An [Istio ambient](https://istio.io/latest/docs/ambient/) service mesh in one install: every pod
in a labelled namespace gets a SPIFFE identity and talks mutual TLS through its node's ztunnel,
with no sidecars and no restarts. All images are QuenchWorks builds: CVE-gated, pinned by digest and
cosign-signed.

| Component | Name in the cluster |
|---|---|
| istiod (control plane, CA) | Deployment and Service `istiod` |
| Istio CNI node agent | DaemonSet `istio-cni-node` |
| ztunnel (L4 proxy) | DaemonSet `ztunnel` |
| istio-proxyv2 (waypoint or gateway, only where you ask for one) | a Deployment per Gateway of class `istio-waypoint` or `istio` |

All four run the same Istio version, the chart's `appVersion`.

## Install

```bash
helm install mesh oci://ghcr.io/quenchworks/charts/mesh-stack -n istio-system --create-namespace
kubectl label namespace <ns> istio.io/dataplane-mode=ambient
kubectl -n istio-system logs ds/ztunnel | grep 'connection complete'
```

The stack wires ambient once: istiod is named `istiod` (ztunnel's default address), runs with
`PILOT_ENABLE_AMBIENT=true`, and trusts `istio-system/ztunnel` to request certificates for the
pods on its node. It must go into `istio-system`; the install refuses any other namespace.

The node's own CNI keeps doing pod networking; istio-cni chains itself after it. Opt one pod out
of a meshed namespace with the label `istio.io/dataplane-mode=none`.

## Waypoints (L7)

ztunnel works at L4. For HTTP routing, header changes, retries or traffic splitting, install the Gateway
API CRDs and give the namespace a waypoint:

```bash
helm install gateway-api-crds oci://ghcr.io/quenchworks/charts/gateway-api-crds   # once per cluster
kubectl apply -n <ns> -f - <<'EOF'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: waypoint
  labels:
    istio.io/waypoint-for: service
spec:
  gatewayClassName: istio-waypoint
  listeners:
    - {name: mesh, port: 15008, protocol: HBONE}
EOF
kubectl label namespace <ns> istio.io/use-waypoint=waypoint
```

HTTPRoutes whose `parentRefs` name a Service in that namespace now apply. Waypoints need RBAC that lets
istiod create Deployments, Services and ServiceAccounts in any namespace; set
`istiod.waypoint.enabled=false` and `istiod.gateway.enabled=false` if you only use L4.

## Gateways (ingress and egress)

With the Gateway API CRDs installed, a Gateway of class `istio` gets its own Envoy and a LoadBalancer
Service named `<gateway>-istio`. Attach HTTPRoutes to it; traffic to meshed pods continues as mutual TLS.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: edge
  namespace: edge
spec:
  gatewayClassName: istio
  listeners:
    - {name: http, port: 80, protocol: HTTP, allowedRoutes: {namespaces: {from: All}}}
```

No load balancer in the cluster? Annotate the Gateway with `networking.istio.io/service-type: ClusterIP`.

## Not included

Sidecar injection and Istio's CRDs (PeerAuthentication,
AuthorizationPolicy, ...). Values for each component go under `istiod`, `istio-cni` and `ztunnel`.

## Release gate

The gate installs this stack into kind and meshes a namespace. It passes only when ztunnel logs a
client's request over HBONE with SPIFFE identities on both ends, and a waypoint then routes a GET,
refuses a POST and is reported as bound to the Service. A client outside the mesh then reaches the pod
through a gateway over HTTP and HTTPS, and a host with no route gets a 404.

The chart depends on the `quench-common`, `istiod`, `istio-cni` and `ztunnel` charts from
`oci://ghcr.io/quenchworks/charts`.
