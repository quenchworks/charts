# Quenchworks istiod

The [Istio](https://istio.io) control plane -- `pilot-discovery`: the xDS
discovery server, the mesh certificate authority and namespace configuration --
on a minimal, nonroot, CVE-gated QuenchWorks image built from source, cosign-signed
and pinned by digest.

## Install

```sh
helm install istiod oci://ghcr.io/quenchworks/charts/istiod
```

The chart boots with zero configuration: the pod authenticates to the Kubernetes
API with its own ServiceAccount and becomes ready once the discovery server is
up (`:8080/ready`).

## Verify

```sh
kubectl port-forward svc/istiod 15014:15014
curl http://127.0.0.1:15014/version   # the stamped image version
curl http://127.0.0.1:15014/metrics   # pilot_* and istiod_* metrics
```

## What this chart deliberately does NOT ship

**No Istio CRDs.** VirtualService, DestinationRule, Gateway and friends are a
large bundle, and Helm stores the whole rendered release in one Secret capped at
1 MiB. Install the CRD bundle once per cluster from upstream's `istioctl`/base
manifest instead.

**No sidecar injection.** The chart installs no injection webhook, so pods are meshed through ambient
mode (below), not with sidecars. Ingress and egress gateways (class `istio`) are not included either.

## Ambient mode

With the QuenchWorks `istio-cni` and `ztunnel` charts this istiod runs an ambient (sidecar-less)
L4 mesh. Install it as `istiod` in `istio-system`, with ambient on and ztunnel trusted to request
certificates for the pods on its node:

```sh
helm install istiod oci://ghcr.io/quenchworks/charts/istiod -n istio-system --create-namespace \
  --set fullnameOverride=istiod \
  --set 'extraEnvVars[0].name=PILOT_ENABLE_AMBIENT' --set-string 'extraEnvVars[0].value=true' \
  --set 'extraEnvVars[1].name=CA_TRUSTED_NODE_ACCOUNTS' --set 'extraEnvVars[1].value=istio-system/ztunnel'
```

### Waypoints (L7)

Ambient's ztunnel works at L4. For HTTP routing, header changes, retries or traffic splitting, add a
waypoint: an Envoy proxy that runs the QuenchWorks `istio-proxyv2` image at the same Istio version.

```sh
helm install gateway-api-crds oci://ghcr.io/quenchworks/charts/gateway-api-crds   # once per cluster
helm upgrade istiod oci://ghcr.io/quenchworks/charts/istiod -n istio-system --reuse-values \
  --set waypoint.enabled=true
```

Then create a Gateway of class `istio-waypoint` in the namespace and point the namespace at it:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: waypoint
  namespace: my-app
  labels:
    istio.io/waypoint-for: service
spec:
  gatewayClassName: istio-waypoint
  listeners:
    - name: mesh
      port: 15008
      protocol: HBONE
```

```sh
kubectl label namespace my-app istio.io/use-waypoint=waypoint
```

istiod creates the waypoint's Deployment and Service, and HTTPRoutes whose `parentRefs` name a Service
now apply. `waypoint.enabled` needs istiod to be named `istiod` in `istio-system`, and the render fails
otherwise, because waypoints dial that address. It also lets istiod create Deployments, Services and
ServiceAccounts in any namespace, and ConfigMaps (the CA root) in every one; leave it off if you only
use L4. If a NetworkPolicy guards your namespace, allow port 15008 to the waypoint pods.

### Gateways (ingress and egress)

`gateway.enabled=true` gives every Gateway of class `istio` its own Envoy, on the same image and with
the same requirements as waypoints:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: edge
  namespace: edge
spec:
  gatewayClassName: istio
  listeners:
    - name: https
      port: 443
      protocol: HTTPS
      tls:
        certificateRefs: [{name: edge-tls}]   # a kubernetes.io/tls Secret in this namespace
      allowedRoutes: {namespaces: {from: All}}
```

Attach HTTPRoutes to it from any namespace. The Service `edge-istio` is a LoadBalancer; without one in
your cluster, annotate the Gateway with `networking.istio.io/service-type: ClusterIP`. Traffic from the
gateway to a meshed pod is mutual TLS under the gateway's own identity, and it skips the namespace's
waypoint unless the Service carries `istio.io/ingress-use-waypoint=true`. The pod binds ports 80 and 443
as a nonroot user through the safe sysctl `net.ipv4.ip_unprivileged_port_start`.

`AuthorizationPolicy` and the other Istio policies need Istio's CRDs, which this chart does not ship.

## Configuration

| Key | Default | Description |
| --- | --- | --- |
| `image.repository` / `image.digest` | pinned | Image, always pinned by digest. |
| `replicaCount` | `1` | Stateless; scale out freely. |
| `command` / `args` | discovery on `:8080`/`:15014` | Override to pass pilot flags (e.g. `--trust-domain`, `--profiles`). |
| `service.xdsPort` / `xdsSecurePort` | `15010` / `15012` | xDS plaintext / TLS listeners (binary defaults). |
| `service.httpPort` / `monitoringPort` | `8080` / `15014` | Debug+ready / Prometheus metrics. |
| `rbac.create` | `true` | ClusterRole for the mesh read set + events. |
| `waypoint.enabled` | `false` | Let istiod run waypoint proxies (L7) for ambient namespaces. |
| `waypoint.image.*` | pinned | `istio-proxyv2`, always pinned by digest. |
| `waypoint.resources` | 100m / 128Mi, up to 2 CPU / 1Gi | Resources of each waypoint pod. |
| `gateway.enabled` | `false` | Let istiod run gateways for Gateways of class `istio`, on `waypoint.image`. |
| `gateway.resources` | 100m / 128Mi, up to 2 CPU / 1Gi | Resources of each gateway pod. |
| `networkPolicy.*` | enabled, in-cluster only | `allowExternal: true` opens xDS ingress cluster-wide. |

Standard quench-common knobs (`nodeSelector`, `affinity`, `tolerations`,
`extraEnvVars`, `extraVolumes`, `sidecars`, probe overrides, security contexts)
are supported as in every Quenchworks chart.

## Security

Runs as uid 1001, read-only root filesystem, all capabilities dropped. The
ClusterRole is read-only over the mesh resources plus `events` create/patch --
the least pilot-discovery needs to discover and report.
