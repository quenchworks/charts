# Quenchworks Element Web

Hardened, self-hosted [Element Web](https://github.com/element-web/element-web)
virtual whiteboard for sketching hand-drawn-style diagrams, served as a static
SPA by nginx on a minimal, nonroot, CVE-gated image built from source, cosign-signed
and pinned by digest. This is the static, no-backend build: drawings live in the
browser's local storage, there is no account, database, or server-side state.

## Install

```bash
helm install board oci://ghcr.io/quenchworks/charts/element-web
```

nginx serves the app nonroot on container port 8080; the Service exposes HTTP 80.
Open it over a port-forward:

```bash
kubectl port-forward svc/board-element-web 8080:80
# visit http://127.0.0.1:8080
```

Turn on CPU autoscaling for spiky read traffic:

```bash
helm install board oci://ghcr.io/quenchworks/charts/element-web \
  --set autoscaling.enabled=true \
  --set autoscaling.maxReplicas=8
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/element-web \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each build also ships an SPDX SBOM and SLSA provenance attestation. Verify them
with `gh attestation verify oci://ghcr.io/quenchworks/images/element-web --owner quenchworks`.

## Values

| Key                                          | Default                                 | Notes                                                                                     |
| -------------------------------------------- | --------------------------------------- | ----------------------------------------------------------------------------------------- |
| `image.repository`                           | `ghcr.io/quenchworks/images/element-web` |                                                                                           |
| `image.digest`                               | (CI-written)                            | Required. Charts pin by digest, never a tag.                                              |
| `image.pullPolicy`                           | `IfNotPresent`                          |                                                                                           |
| `nameOverride`                               | `""`                                    | Override the chart name in resource names.                                                |
| `replicaCount`                               | `1`                                     | Stateless Deployment (ignored when autoscaling is on).                                    |
| `resources.requests`                         | `cpu 25m / mem 32Mi`                    |                                                                                           |
| `resources.limits`                           | `cpu 250m / mem 128Mi`                  |                                                                                           |
| `service.type`                               | `ClusterIP`                             | `ClusterIP`, `NodePort`, or `LoadBalancer`.                                               |
| `service.port`                               | `80`                                    | Service maps 80 → container 8080.                                                         |
| `service.httpsPort`                          | `443`                                   | Service port for the TLS listener (container 8443) when `tls.enabled`.                    |
| `tls.enabled`                                | `false`                                 | Serve HTTPS on Element Web's own listener; the certificate is mounted at `/tls`.           |
| `tls.existingSecret`                         | `""`                                    | Use this `kubernetes.io/tls` Secret (1st choice).                                         |
| `tls.certManager.enabled`                    | `false`                                 | Request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice).       |
| `tls.selfSigned.validityDays`                | `365`                                   | Otherwise Helm generates a CA + certificate, kept across upgrades.                        |
| `autoscaling.enabled`                        | `false`                                 | HPA on CPU (autoscaling/v2).                                                              |
| `autoscaling.minReplicas`                    | `1`                                     |                                                                                           |
| `autoscaling.maxReplicas`                    | `5`                                     |                                                                                           |
| `autoscaling.targetCPUUtilizationPercentage` | `80`                                    |                                                                                           |
| `serviceAccount.create`                      | `true`                                  | Token automount is off.                                                                   |
| `serviceAccount.name`                        | `""`                                    | Use an existing ServiceAccount.                                                           |
| `rbac.create`                                | `false`                                 | Minimal Role/RoleBinding.                                                                 |
| `networkPolicy.enabled`                      | `true`                                  | Restricts ingress.                                                                        |
| `networkPolicy.allowExternal`                | `true`                                  | Set `false` to restrict ingress to the release namespace.                                 |
| `podDisruptionBudget.enabled`                | `true`                                  | `maxUnavailable: 1`.                                                                        |
| `ingress.enabled`                            | `false`                                 | Create an Ingress. With `tls.enabled` it routes to 443: set the controller's backend protocol to HTTPS. |
| `ingress.className`                          | `""`                                    | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`                        | `{}`                                    | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`                        | `null`                                  | Backend port. Unset resolves `service.port`, then `service.ports.http` / `.https`.        |
| `ingress.hosts`                              | `[]`                                    | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                                | `[]`                                    | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

Plus the shared `quench-common` knobs (scheduling, probes, sidecars, init
containers, extra env/volumes, security contexts, update strategy).

## Architecture

A stateless Deployment runs nginx serving the pre-built Element Web SPA on
container port `8080` (nonroot). The Service maps port 80 to the container's
`http` port. Because the app is a static bundle with no backend, the workload
scales horizontally with no coordination, enable `autoscaling` (HPA on CPU) or
raise `replicaCount`. Liveness and readiness both `httpGet /` (a 200 means the
SPA is being served). The container runs on a read-only root filesystem; nginx
writes its pid and temp paths under a writable `/tmp` emptyDir, which is the only
writable mount. There is no persistence. Expose it beyond the cluster with your
own Ingress or a `LoadBalancer` service.

## Configuration examples

Front it with a LoadBalancer:

```yaml
service:
  type: LoadBalancer
  port: 80
```

Autoscale and spread across nodes (the last two keys flow through
`quench-common`):

```yaml
autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 10
  targetCPUUtilizationPercentage: 70
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        app.kubernetes.io/name: element-web
```

## Uninstall

```bash
helm uninstall board
```

Nothing persists, the workload is stateless and holds no PVCs or Secrets.

## Notes

The chart depends on the `quench-common` library chart, pulled from
`oci://ghcr.io/quenchworks/charts/quench-common`. The container runs as nonroot
on a read-only root filesystem with all capabilities dropped, and the image is
pinned by digest. This is the offline/no-backend build of Element Web, for
real-time collaboration you would run the separate Element Web room/storage
services, which this chart does not deploy.
