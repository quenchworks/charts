# Quenchworks istio-crds

Istio's custom resource definitions, for the QuenchWorks
[`istiod`](https://github.com/quenchworks/charts/tree/main/quench/istiod) chart. You need them for
`PeerAuthentication`, `AuthorizationPolicy`, `VirtualService`, `DestinationRule` and the other Istio
types. Ambient L4, waypoints and gateways that use the Gateway API work without them.

The chart has no image and nothing to configure.

## Install

```sh
helm install istio-crds oci://ghcr.io/quenchworks/charts/istio-crds -n istio-system --create-namespace
```

Install it once per cluster, before or after istiod. A running istiod picks the types up.

For example, refuse plain-text connections to every pod with a sidecar in a namespace:

```yaml
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata:
  name: default
  namespace: my-app
spec:
  mtls:
    mode: STRICT
```

## What it installs

| Kind | API version | Use |
|---|---|---|
| `TrafficExtension` | `extensions.istio.io/v1alpha1` | Extends the proxies in the traffic path. |
| `WasmPlugin` | `extensions.istio.io/v1alpha1` | Adds a WebAssembly filter to the proxies. |
| `DestinationRule` | `networking.istio.io/v1` | Load balancing, TLS and outlier detection for traffic to a service. |
| `EnvoyFilter` | `networking.istio.io/v1alpha3` | Changes the Envoy configuration that istiod generates. |
| `Gateway` | `networking.istio.io/v1` | Istio's own gateway listeners, separate from the Gateway API. |
| `ProxyConfig` | `networking.istio.io/v1beta1` | Proxy settings per namespace or workload. |
| `ServiceEntry` | `networking.istio.io/v1` | Adds a service outside the mesh to the service registry. |
| `Sidecar` | `networking.istio.io/v1` | Limits what a sidecar accepts and can reach. |
| `VirtualService` | `networking.istio.io/v1` | HTTP, TCP and TLS routing rules for a service. |
| `WorkloadEntry` | `networking.istio.io/v1` | A workload outside Kubernetes, such as a virtual machine. |
| `WorkloadGroup` | `networking.istio.io/v1` | A template for WorkloadEntry objects. |
| `AuthorizationPolicy` | `security.istio.io/v1` | Who may call a workload, and how. |
| `PeerAuthentication` | `security.istio.io/v1` | Whether a workload requires mutual TLS. |
| `RequestAuthentication` | `security.istio.io/v1` | Checks the JSON Web Tokens on requests. |
| `Telemetry` | `telemetry.istio.io/v1alpha1` | Metrics, access logs and tracing of the proxies. |

The API version is the one Kubernetes stores; older versions are served as upstream defines them.

## Upgrade and uninstall

`helm upgrade` updates the CRDs. `helm uninstall` leaves them in place, because deleting a CRD deletes
every object of that kind. To install the chart again later, use the same release name and namespace.

If the CRDs came from `istioctl` or Istio's `base` chart, hand them to this release first:

```sh
for c in $(kubectl get crd -o name | grep 'istio\.io$'); do
  kubectl label --overwrite "$c" app.kubernetes.io/managed-by=Helm
  kubectl annotate --overwrite "$c" meta.helm.sh/release-name=istio-crds \
    meta.helm.sh/release-namespace=istio-system
done
```

## Provenance

`templates/crds.yaml` is `manifests/charts/base/files/crd-all.gen.yaml` from Istio 1.32.2, unchanged.
Its sha256 is `c65d3908ee5eefea7cb5f3baad2622455fd7b483e920ee428500b44da73f2601`. The release
workflow compares it with upstream before every release.

## Release gate

The gate starts a sidecar mesh with the QuenchWorks charts and adds this chart to it. It passes when a
STRICT `PeerAuthentication` refuses a client without a sidecar and still accepts one with a sidecar,
and an `AuthorizationPolicy` refuses POST and lets GET through.
