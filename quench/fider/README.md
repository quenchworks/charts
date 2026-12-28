# Quenchworks fider

Hardened [Fider](https://fider.io/), a portal where people post ideas, vote and
comment, and your team answers with a status. The image is minimal, nonroot,
CVE-gated and pinned by digest. A bundled PostgreSQL makes the install
self-contained; you can also bring your own.

## Install

Fider signs people in with a link sent by email, so give it a mail server and
the address people will open:

```bash
helm install my-fider oci://ghcr.io/quenchworks/charts/fider \
  --set baseURL=https://feedback.example.com \
  --set smtp.host=smtp.example.com \
  --set smtp.from=feedback@example.com \
  --set smtp.username=feedback --set smtp.password='...'
```

Open the address, name your site and enter your email address: that person
becomes the administrator. Then run the upgrade with `signUpDisabled=true`.

> **Without `smtp.host` nobody can sign in**, the first administrator included.
> OAuth is the other way in: pass `OAUTH_GITHUB_CLIENTID`, `OAUTH_GITHUB_SECRET`
> and friends through `extraEnvVarsSecret`.

## How it starts

An init container named `migrate` creates or updates the tables before each
start. It fails until the database answers and Kubernetes repeats it, so one or
two restarts on the first install are normal.

## External PostgreSQL

```yaml
postgresql:
  enabled: false
externalDatabase:
  host: my-postgres.db.svc.cluster.local
  port: 5432
  user: fider
  password: change-me
  database: fider
  sslmode: require
```

Or point at a Secret that holds the whole connection string:

```yaml
postgresql:
  enabled: false
externalDatabase:
  existingSecret: my-db-secret
  existingSecretURLKey: database-url # postgres://user:pass@host:5432/db?sslmode=require
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/fider \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/fider \
  --owner quenchworks
```

## Values

| Key | Default | Notes |
| --- | --- | --- |
| `image.digest` | (CI-written) | Charts pin by digest, never a tag. |
| `replicaCount` | `1` | All state is in PostgreSQL. |
| `baseURL` | `http://localhost:3000` | The address people open. Sign-in only works from it. |
| `locale` | `en` | Interface language. |
| `signUpDisabled` | `false` | Set to `true` once your site exists. |
| `jwtSecret.value` | `""` | At least 32 characters. Empty: generated once and kept. |
| `jwtSecret.existingSecret` | `""` | Read the key from your own Secret (`jwtSecret.existingSecretKey`). |
| `smtp.host` / `smtp.port` | `""` / `587` | Mail server for the sign-in links. |
| `smtp.from` | `noreply@example.com` | Sender address. |
| `smtp.username` / `smtp.password` | `""` | Or `smtp.existingSecret` with `smtp.existingSecretKey`. |
| `smtp.startTLS` / `smtp.implicitTLS` | `true` / `false` | For port 465 set them to `false` / `true`. |
| `postgresql.enabled` | `true` | Bundled hardened PostgreSQL. |
| `postgresql.auth.password` | generated | In the Secret `<release>-postgresql`. An install from before chart 1.1 keeps the password it has: `fider`, unless you had set one. |
| `externalDatabase.*` | (unset) | Used when `postgresql.enabled=false`. |
| `containerPort` / `service.port` | `3000` / `80` | |
| `extraEnvVars`, `extraEnvVarsSecret` | `[]`, `""` | Any other [Fider setting](https://docs.fider.io/hosting-instance/). |
| `networkPolicy.enabled` | `true` | Ingress from the namespace only; `allowExternal: true` opens it. |
| `podDisruptionBudget.enabled` | `false` | Useful from two replicas on. |
| `ingress.enabled`             | `false`                               | Create an Ingress. |
| `ingress.className`           | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                                | Backend port. Unset resolves `service.port`.        |
| `ingress.hosts`               | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped; only an `emptyDir` `/tmp` is writable. Uploaded images are kept in the
database. The connection string, session key and mail password live in a Secret.
