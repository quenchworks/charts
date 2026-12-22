# Quenchworks Komodo

Hardened [Komodo](https://github.com/moghtech/komodo) Core: build and deploy software across many Docker hosts, with
compose stacks, container deployments, image builds, procedures, actions and Git-backed resource syncs. The image
builds Core and the `km` CLI from the release tag in Rust on Wolfi with the web UI built from the same tag, ships Deno
for actions, runs as uid 1001 on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by
digest.

The chart runs one Core on a bundled standalone MongoDB (or your own MongoDB or FerretDB), keeps Core's private key,
sync files and repo cache on a PVC, and generates the first admin's password, the JWT signing secret and the webhook
secret.

## Install

```bash
helm install komodo oci://ghcr.io/quenchworks/charts/komodo -n komodo --create-namespace \
  --set host=https://komodo.example.com
```

Sign in as `admin`; read the password from the chart Secret (see the install notes). It only seeds the account on
first start: change it in the UI afterwards.

## Docker hosts

Core manages Docker hosts through Komodo Periphery agents, which run on each host next to its Docker socket. The
hardened agent image is `ghcr.io/quenchworks/images/komodo-periphery`. Add a server in the UI and start the agent on
the host with the onboarding key it shows; the agent connects out to Core at `host`, so Core needs no route to the
hosts. Core's private key (`core.key` on the PVC) is what agents trust: keep the volume.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `host` | `""` | Public URL (`KOMODO_HOST`) for OAuth redirects, webhooks and agents. Empty: the in-cluster Service URL |
| `admin.username` | `admin` | The admin created on first start with local login |
| `admin.password` | `""` | Generated when empty; seeds the admin on first start only |
| `secret.existingSecret` | `""` | A Secret with `admin-password`, `jwt-secret` and `webhook-secret` |
| `mongodb.enabled` | `true` | Bundled standalone MongoDB; Core connects as root with the MongoDB chart's password |
| `externalMongodb.existingSecret` | `""` | A Secret with a `mongodb://` URI (key `mongodb-uri`) when the bundled one is off |
| `persistence.size` | `2Gi` | `core.key`, sync files and the repo cache under `/data` |
| `settings` | `{}` | More settings as environment variables (`KOMODO_TITLE`, `KOMODO_OIDC_*`, ...) |

Core runs one replica: it runs schedules, polling and procedures that a second Core would repeat. Keep `jwt-secret`:
a new one signs every user out.

## Upgrading to Komodo 2.4

- Back up MongoDB first. Core encrypts the secrets it stores there on the first start, and going
  back to 2.3 needs that backup.
- The encryption key is `encryption.key` on the data volume, next to `core.key`. Without it the
  encrypted values cannot be recovered, so back it up apart from the database. With
  `persistence.enabled=false` the key is lost with the pod: set `KOMODO_ENCRYPTION_KEY` in
  `settings` instead.
- Periphery agents that still use a passkey can no longer connect.
- A `jwt-secret` of your own must have at least 32 characters.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/komodo-core \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
