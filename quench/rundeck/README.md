# Quenchworks rundeck

Hardened [Rundeck](https://www.rundeck.com/): run scripts and commands across
your servers on demand or on a schedule, with access control, a web UI and an
API. The image is nonroot, CVE-gated and pinned by digest. A bundled PostgreSQL
makes the install self-contained; you can also bring your own.

## What is different from upstream

- **No default logins.** Upstream creates `admin:admin` and `user:user`. This
  chart creates one `admin` with a generated password.
- **Stored keys are encrypted** from the first start.
- **`/monitoring` is closed.** Upstream serves metrics and a thread dump to
  anyone, without a login. Open it with `monitoring.enabled=true`.

## Install

```bash
helm install my-rundeck oci://ghcr.io/quenchworks/charts/rundeck \
  --set baseURL=https://rundeck.example.com
```

The first start takes about a minute. Sign in as `admin` with:

```bash
kubectl get secret my-rundeck-rundeck -o jsonpath='{.data.admin-password}' | base64 -d ; echo
```

## Backups

**Back up the volume and the database together.** Jobs, history and stored keys
are in PostgreSQL; the key that decrypts them is in
`server/config/rundeck-config.properties` on the volume. One without the other
cannot be restored.

## The admin password

It is written to `server/config/realm.properties` on the volume on the first
start. Changing `admin.password` later changes the Secret only; edit that file
to change the login, or add more users there.

## Reaching your servers

Jobs run in the Rundeck container (it has `bash` and the OpenSSH client) or on
other machines over SSH. Add the machines as nodes in a project and their
private key under Key Storage.

## External PostgreSQL

```yaml
postgresql:
  enabled: false
externalDatabase:
  host: my-postgres.db.svc.cluster.local
  user: rundeck
  database: rundeck
  sslmode: require
  existingSecret: my-db-secret # key: password
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/rundeck \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/rundeck \
  --owner quenchworks
```

## Values

| Key | Default | Notes |
| --- | --- | --- |
| `image.digest` | (CI-written) | Charts pin by digest, never a tag. |
| `replicaCount` | `1` | One server per volume; `0` stops it. |
| `baseURL` | `http://localhost:4440` | The address people open. Applied at every start. |
| `admin.password` | `""` | First start only. Empty: generated. |
| `admin.existingSecret` | `""` | Read it from your own Secret (`admin.existingSecretKey`). |
| `monitoring.enabled` | `false` | Opens `/monitoring`, which needs no login. |
| `persistence.enabled` / `.size` | `true` / `10Gi` | The volume at `/home/rundeck`. |
| `persistence.existingClaim` | `""` | Use your own claim. |
| `postgresql.enabled` | `true` | Bundled hardened PostgreSQL. |
| `postgresql.auth.password` | generated | In the Secret `<release>-postgresql`. An install from before chart 1.1 keeps the password it has: `rundeck`, unless you had set one. |
| `externalDatabase.*` | (unset) | Used when `postgresql.enabled=false`. |
| `resources.limits.memory` | `2Gi` | Java takes 75% of it. |
| `service.port` | `80` | |
| `extraEnvVars`, `extraEnvVarsSecret` | `[]`, `""` | More environment variables. |
| `networkPolicy.enabled` | `true` | Ingress from the namespace only; `allowExternal: true` opens it. |
| `ingress.enabled`             | `false`                               | Create an Ingress. |
| `ingress.className`           | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                                | Backend port. Unset resolves `service.port`.        |
| `ingress.hosts`               | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped. Writable: the volume at `/home/rundeck` and an `emptyDir` at `/tmp`.
