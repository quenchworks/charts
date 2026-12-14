# Quenchworks Docmost

Hardened [Docmost](https://github.com/docmost/docmost): a collaborative wiki and documentation tool with
real-time editing, spaces, page history, comments, diagrams and permissions. The image builds the server and the
client from source on Node 26; it runs as uid 1001 on a read-only root filesystem and is CVE-gated at build,
cosign-signed and pinned by digest.

The chart runs Docmost on the bundled QuenchWorks PostgreSQL and Valkey, with one volume for attachments.
Database migrations run at start. The session secret (`APP_SECRET`) is generated once and kept on upgrade.

The client ships Docmost's enterprise UI files as upstream's own image does (they are under the Docmost
Enterprise License); the enterprise features stay off without a Docmost subscription.

## Install

```bash
helm install docs oci://ghcr.io/quenchworks/charts/docmost \
  --set appUrl=https://docs.example.com \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=docs.example.com' \
  --set 'ingress.hosts[0].paths[0].path=/' --set 'ingress.hosts[0].paths[0].pathType=Prefix' \
  --set 'ingress.tls[0].hosts[0]=docs.example.com' --set 'ingress.tls[0].secretName=docs-tls'
```

Open `https://docs.example.com/setup` and create the workspace: the first account set up there owns it. Invite
everyone else from Settings > Members. The editor keeps a websocket open, so the ingress controller must pass
`Upgrade` headers (ingress-nginx does by default).

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appUrl` | required | The URL people open Docmost on; links, invitations and the client config use it |
| `secret.existingSecret` | `""` | Your own Secret with the key `app-secret` (32+ characters) |
| `persistence.size` | `10Gi` | Attachments and imports (local storage) |
| `persistence.existingClaim` | `""` | Use your own PersistentVolumeClaim |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.existingSecret` with a `DATABASE_URL` |
| `valkey.enabled` | `true` | The bundled Valkey; or `externalRedis.existingSecret` with a `REDIS_URL` |
| `settings` | `{}` | More environment variables: `MAIL_DRIVER`, `SMTP_HOST`, `SMTP_PORT`, `MAIL_FROM_ADDRESS`, `FILE_UPLOAD_SIZE_LIMIT`, `STORAGE_DRIVER`, `AWS_S3_*` |
| `extraEnvVarsSecret` | `""` | A Secret for `SMTP_PASSWORD`, `AWS_S3_SECRET_ACCESS_KEY` and other secrets |
| `ingress.*` | off | Docmost has no TLS listener: terminate TLS at the Ingress |

Without mail settings, invitations and password resets cannot be emailed. The storage volume is ReadWriteOnce,
so the chart runs one replica and upgrades with the Recreate strategy; switch to S3 storage to drop the volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/docmost \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
