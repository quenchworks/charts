# Quenchworks gotify

Hardened [gotify](https://gotify.net/) push-notification server on a minimal,
nonroot, CVE-gated image pinned by digest. Single node; persists its SQLite DB and
uploaded images/plugins to a PVC.

## Install

```bash
helm install my-gotify oci://ghcr.io/quenchworks/charts/gotify
```

Then port-forward and open the web UI:

```bash
kubectl port-forward svc/my-gotify-gotify 8080:80
# http://127.0.0.1:8080
```

The first admin is `admin`, with a generated password:

```bash
kubectl get secret my-gotify-gotify -o jsonpath='{.data.GOTIFY_DEFAULTUSER_PASS}' | base64 -d
```

To choose your own, set `admin.username` and `admin.password`, or put `GOTIFY_DEFAULTUSER_NAME` and
`GOTIFY_DEFAULTUSER_PASS` into a Secret and name it in `extraEnvVarsSecret`. Gotify reads them at the first start only.

> **Upgrading from a chart before 1.2:** Gotify keeps the password that your admin has. If you never changed it, it is
> still `admin`, which everybody knows. Change it now under User settings: the chart cannot do it for you.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/gotify \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/gotify \
  --owner quenchworks
```

## Values

| Key                           | Default                             | Notes                                                                                     |
| ----------------------------- | ----------------------------------- | ----------------------------------------------------------------------------------------- |
| `image.repository`            | `ghcr.io/quenchworks/images/gotify` |                                                                                           |
| `image.digest`                | (CI-written)                        | Required. Charts pin by digest, never a tag.                                              |
| `replicaCount`                | `1`                                 | Stateful single node (SQLite); do not scale out.                                          |
| `containerPort`               | `8080`                              | Port gotify binds (nonroot). Wired to `GOTIFY_SERVER_PORT`.                               |
| `service.port`                | `80`                                | Service port, forwards to the container's `http` port.                                    |
| `service.httpsPort`           | `443`                               | Service port for the TLS listener (container 8443) when `tls.enabled`.                    |
| `tls.enabled`                 | `false`                             | Serve HTTPS on Gotify's own listener; the certificate is mounted at `/tls`.               |
| `tls.existingSecret`          | `""`                                | Use this `kubernetes.io/tls` Secret (1st choice).                                         |
| `tls.certManager.enabled`     | `false`                             | Request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice).       |
| `tls.selfSigned.validityDays` | `365`                               | Otherwise Helm generates a CA + certificate, kept across upgrades.                        |
| `admin.username`              | `admin`                             | The first admin, made at the first start.                                                 |
| `admin.password`              | generated                           | Its first password, in the Secret of the release.                                         |
| `persistence.enabled`         | `true`                              | 1Gi PVC mounted at `/app/data` (DB + images + plugins).                                   |
| `persistence.size`            | `1Gi`                               |                                                                                           |
| `persistence.existingClaim`   | `""`                                | Bind an existing PVC instead of provisioning one.                                         |
| `serviceAccount.create`       | `true`                              | Token automount is off.                                                                   |
| `rbac.create`                 | `false`                             | Minimal empty Role/RoleBinding when enabled.                                              |
| `networkPolicy.enabled`       | `true`                              | Client ingress from the namespace; set `allowExternal: true` to open it.                  |
| `podDisruptionBudget.enabled` | `true`                              | `maxUnavailable: 1`.                                                                        |
| `ingress.enabled`             | `false`                             | Create an Ingress. With `tls.enabled` it routes to 443: set the controller's backend protocol to HTTPS. |
| `ingress.className`           | `""`                                | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                              | Backend port. Unset resolves `service.port`, then `service.ports.http` / `.https`.        |
| `ingress.hosts`               | `[]`                                | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

Set a deterministic admin password:

```yaml
extraEnvVars:
  - name: GOTIFY_DEFAULTUSER_NAME
    value: admin
  - name: GOTIFY_DEFAULTUSER_PASS
    value: change-me
```

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped. Only the `/app/data` PVC is writable. Gotify serves `/health` (returns
`{"health":"green",...}`), used for both liveness and readiness probes.

## Notes

Single node only: gotify stores everything in a local SQLite database plus a
directory of uploaded images and plugins, so it cannot be horizontally scaled.
For HA you would need an external database backend, tracked as a follow-up.
