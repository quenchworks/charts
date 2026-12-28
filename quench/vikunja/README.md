# Quenchworks vikunja

Hardened [Vikunja](https://vikunja.io/) self-hosted to-do & project-management
app (Go single binary with an embedded frontend) on a minimal, nonroot, CVE-gated
image pinned by digest. Single node; persists its SQLite DB and uploaded
attachments to a PVC.

## Install

```bash
helm install my-vikunja oci://ghcr.io/quenchworks/charts/vikunja
```

Then port-forward and open the web UI:

```bash
kubectl port-forward svc/my-vikunja-vikunja 3456:80
# http://127.0.0.1:3456  (register the first account through the UI)
```

Vikunja needs a secret to sign the sessions. The chart generates it and keeps it in the Secret `my-vikunja-vikunja`, so people stay
signed in when the pod restarts. **If you use `extraEnvVarsSecret` or `extraEnvVarsCM`, put `VIKUNJA_SERVICE_SECRET` in there
yourself:** the chart then makes none, and without it every restart signs everybody out.

When your people have their accounts, close the sign-up:

```yaml
extraEnvVars:
  - name: VIKUNJA_SERVICE_ENABLEREGISTRATION
    value: "false"
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/vikunja \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/vikunja \
  --owner quenchworks
```

## Values

| Key                           | Default                              | Notes                                                                                     |
| ----------------------------- | ------------------------------------ | ----------------------------------------------------------------------------------------- | ----------- |
| `image.repository`            | `ghcr.io/quenchworks/images/vikunja` |                                                                                           |
| `image.digest`                | (CI-written)                         | Required. Charts pin by digest, never a tag.                                              |
| `replicaCount`                | `1`                                  | Stateful single node (SQLite); do not scale out.                                          |
| `containerPort`               | `3456`                               | Port vikunja binds (nonroot). Wired to `VIKUNJA_SERVICE_INTERFACE`.                       |
| `service.port`                | `80`                                 | Service port, forwards to the container's `http` port.                                    |
| `persistence.enabled`         | `true`                               | 1Gi PVC; DB at `/db`, uploaded files at `/files` (subpaths of one claim).                 |
| `persistence.size`            | `1Gi`                                |                                                                                           |
| `persistence.existingClaim`   | `""`                                 | Bind an existing PVC instead of provisioning one.                                         |
| `serviceAccount.create`       | `true`                               | Token automount is off.                                                                   |
| `rbac.create`                 | `false`                              | Minimal empty Role/RoleBinding when enabled.                                              |
| `networkPolicy.enabled`       | `true`                               | Client ingress from the namespace; set `allowExternal: true` to open it.                  |
| `podDisruptionBudget.enabled` | `true`                               | `maxUnavailable: 1`.                                                                        |
| `ingress.enabled`             | `false`                              | Create an Ingress for this chart. HTTP only.                                              |
| `ingress.className`           | `""`                                 | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                 | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                               | Backend port. Unset resolves `service.port`, then `service.ports.http` / `.https`.        |
| `ingress.hosts`               | `[]`                                 | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                 | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped. Only the `/db` and `/files` PVC subpaths are writable. Vikunja serves
`/api/v1/info` (returns 200 JSON once the server and DB are up), used for both
liveness and readiness probes.

## Notes

Single node only: vikunja stores everything in a local SQLite database plus a
directory of uploaded attachments, so it cannot be horizontally scaled. For HA
you would need an external database backend (PostgreSQL/MySQL), tracked as a
follow-up.
