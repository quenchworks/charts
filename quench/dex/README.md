# Quenchworks Dex

Hardened [Dex](https://github.com/dexidp/dex) (the CNCF OpenID Connect identity
provider and federated SSO gateway) on a minimal, nonroot, CVE-gated image, pinned by
digest and cosign-signed.

## Install

```sh
helm install dex oci://ghcr.io/quenchworks/charts/dex
```

Dex runs nonroot on a read-only root filesystem. The image entrypoint is
`dex serve`; this chart starts it as `dex serve /etc/dex/config.yaml`, rendering
`config.yaml` into a ConfigMap and mounting it at `/etc/dex/config.yaml`.

## Ports

| Port   | Name        | Purpose                                  |
| ------ | ----------- | ---------------------------------------- |
| `5556` | `http`      | OIDC issuer + login UI                   |
| `5557` | `grpc`      | gRPC API                                 |
| `5558` | `telemetry` | health (`/healthz`) + Prometheus metrics |

Liveness/readiness probe `GET /healthz` on the telemetry port (`5558`).

Check the discovery document over a port-forward:

```sh
kubectl port-forward svc/dex-dex 5556:5556 5558:5558
curl http://127.0.0.1:5558/healthz
curl http://127.0.0.1:5556/dex/.well-known/openid-configuration
```

## Verify the image

```sh
cosign verify ghcr.io/quenchworks/images/dex \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each build also ships an SPDX SBOM and SLSA provenance attestation. Verify them
with `gh attestation verify oci://ghcr.io/quenchworks/images/dex --owner quenchworks`.

## Configuration

Dex is configured entirely through a single YAML config file. Set `config.yaml`
to a [Dex configuration](https://dexidp.io/docs/configuration/) (issuer, storage,
web, grpc, telemetry, connectors, staticClients, staticPasswords); it is written
to a ConfigMap and mounted at `config.yaml`. Point `config.existingConfigMap` at
an externally-managed ConfigMap (key `config.yaml`) to manage the config out of
band (e.g. to keep connector secrets separate); when set it wins over
`config.yaml`.

### Production note: default storage is in-memory

The default config uses `storage: { type: memory }` so the chart boots on a
read-only root filesystem with no volume. In-memory storage loses all clients,
refresh tokens, and signing keys on every restart and cannot be scaled out, so it
is for evaluation only. The default has no users and no apps, so nobody can sign in, and it
binds the issuer to `0.0.0.0`. Charts before 2.0 had an example user, `admin@example.com` / `password`: if you use the
default config with that login, copy it into your values, with a password of your own.

For production:

- Set a stable, externally reachable issuer URL (e.g. `https://dex.example.com`).
- Switch storage to a shared backend: `postgres`, `etcd`, or `kubernetes`
  (CRDs). For `sqlite3`, add a writable volume via `extraVolumes`/`extraVolumeMounts`
  and point `storage.config.file` at it (read-only rootfs blocks writes elsewhere).
- Add your apps (`staticClients`) and a connector (LDAP, SAML, OIDC, GitHub,
  Google, etc.).

| Value                      | Default                          | Notes                                                                                     |
| -------------------------- | -------------------------------- | ----------------------------------------------------------------------------------------- |
| `image.repository`         | `ghcr.io/quenchworks/images/dex` |                                                                                           |
| `image.digest`             | (CI-maintained)                  | signed multi-arch index                                                                   |
| `replicaCount`             | `1`                              | safe only with shared storage                                                             |
| `config.yaml`              | in-memory, no users              | inline Dex config (rendered + mounted)                                                    |
| `config.existingConfigMap` | `""`                             | external config ConfigMap (key `config.yaml`, wins)                                       |
| `configMountPath`          | `/etc/dex/config.yaml`           | where the config is mounted                                                               |
| `command` / `args`         | `dex` / `serve <config>`         | container command override                                                                |
| `service.type`             | `ClusterIP`                      |                                                                                           |
| `service.ports.http`       | `5556`                           | OIDC issuer + UI                                                                          |
| `service.ports.grpc`       | `5557`                           | gRPC API                                                                                  |
| `service.ports.telemetry`  | `5558`                           | health + metrics                                                                          |
| `service.ports.https`      | `443`                            | HTTPS listener (container 8443), published instead of `http` when `tls.enabled`.         |
| `tls.enabled`              | `false`                          | Serve the OIDC issuer and login UI over HTTPS on the app's own listener; the certificate is mounted at `/tls`. |
| `tls.existingSecret`       | `""`                             | Use this `kubernetes.io/tls` Secret (1st choice).                                         |
| `tls.certManager.enabled`  | `false`                          | Request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice).       |
| `tls.selfSigned.validityDays` | `365`                            | Otherwise Helm generates a CA + certificate, kept across upgrades.                        |
| `ingress.enabled`          | `false`                          | Create an Ingress. With `tls.enabled` it routes to 443: set the backend protocol to HTTPS. |
| `ingress.className`        | `""`                             | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`      | `{}`                             | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`      | `null`                           | Backend port. Unset: `service.ports.https` with `tls.enabled`, else `service.ports.http`.       |
| `ingress.hosts`            | `[]`                             | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`              | `[]`                             | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |
