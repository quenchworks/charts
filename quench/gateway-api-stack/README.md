# Quenchworks gateway-api-stack

Gateway API ingress in one install: the [Gateway API](https://gateway-api.sigs.k8s.io/) CRDs,
[Envoy Gateway](https://gateway.envoyproxy.io/) as the controller with Envoy as the data plane,
[cert-manager](https://cert-manager.io/) issuing each Gateway listener's certificate, and
[ExternalDNS](https://kubernetes-sigs.github.io/external-dns/) publishing each HTTPRoute's
hostname. All images are QuenchWorks builds: CVE-gated, pinned by digest and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| Gateway API CRDs 1.6.1 | gateway-api-crds 0.0.1 | CRDs in `gateway.networking.k8s.io` |
| Envoy Gateway 1.10.1 | envoy-gateway 1.1.2026121300 | Deployment `<release>-envoy-gateway`; one Envoy fleet per Gateway |
| cert-manager 1.21.3 | cert-manager 1.0.2026121002 | Deployments `<release>-cert-manager-{controller,webhook,cainjector}` |
| ExternalDNS 0.23.0 | external-dns 1.0.2026121000 | Deployment `<release>-external-dns` |

The stack turns on the two integrations that are off in the component charts: cert-manager's
Gateway API support (`--enable-gateway-api`) and ExternalDNS's `gateway-httproute` source.

## Install

One release per cluster (the CRDs are cluster-scoped):

```sh
helm install gw oci://ghcr.io/quenchworks/charts/gateway-api-stack -n gateway --create-namespace \
  --set external-dns.provider=<your DNS provider> --wait
```

ExternalDNS defaults to its `inmemory` provider, which writes nowhere. Set `external-dns.provider`,
its credentials and `external-dns.domainFilters` for a real zone (see the external-dns chart).

## First Gateway

The chart creates no GatewayClass, Gateway or ClusterIssuer: Helm cannot create a resource whose
CRD it installs in the same release. Create them after install. A ClusterIssuer (self-signed here;
use ACME or your CA in production), a GatewayClass for Envoy Gateway, an HTTPS Gateway that asks
cert-manager for its certificate, and a route:

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: selfsigned }
spec: { selfSigned: {} }
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata: { name: eg }
spec:
  controllerName: gateway.envoyproxy.io/gatewayclass-controller
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: web
  annotations: { cert-manager.io/cluster-issuer: selfsigned }
spec:
  gatewayClassName: eg
  listeners:
    - name: https
      protocol: HTTPS
      port: 443
      hostname: app.example.com
      tls:
        mode: Terminate
        certificateRefs: [{ kind: Secret, name: web-tls }]
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: app }
spec:
  parentRefs: [{ name: web }]
  hostnames: [app.example.com]
  rules:
    - backendRefs: [{ name: app, port: 80 }]
```

cert-manager sees the annotation and issues `web-tls` for the listener's hostname; Envoy Gateway
programs the Gateway with it; ExternalDNS publishes `app.example.com` for the route.

A Gateway reaches `Programmed` only when it has an address. On a cluster without a LoadBalancer
(kind, bare metal without MetalLB), give the GatewayClass an `EnvoyProxy` with
`envoyService: { type: ClusterIP }` through `parametersRef`. A parametersRef replaces the
envoy-gateway chart's default EnvoyProxy, so repeat the QuenchWorks Envoy image in it (see the
envoy-gateway chart's README).

## Values

Each component is configured under its chart's key: `gateway-api-crds`, `envoy-gateway`,
`cert-manager` and `external-dns`. See those charts' READMEs for every value.

## Not included

A GatewayClass, Gateway or Issuer (see above), a DNS provider's credentials, and the Gateway API
experimental channel CRDs.

## Release gate

The gate installs this stack into kind as one release, creates the objects above (with a ClusterIP
EnvoyProxy and a direct-response route), and passes only when every image is a QuenchWorks build,
the Gateway is programmed on the QuenchWorks Envoy image, cert-manager issues the listener's
certificate from the Gateway annotation alone, Envoy serves the route over HTTPS with exactly that
certificate, and ExternalDNS creates the route's hostname in its zone.

The chart depends on the `quench-common`, `gateway-api-crds`, `envoy-gateway`, `cert-manager` and
`external-dns` charts from `oci://ghcr.io/quenchworks/charts`.
