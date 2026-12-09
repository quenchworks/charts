# Quenchworks tududi

Hardened [tududi](https://github.com/chrisvel/tududi): a self-hosted task and project manager with areas, projects,
notes, recurring tasks and a Telegram bot. The image builds the release tag like upstream's Dockerfile (the React
frontend with webpack, the Express and Sequelize backend with production dependencies only) on Wolfi Node 24,
raises dependencies with published fixes to their fixed releases, and rebuilds bcrypt from source. It runs as uid 1001
on a read-only root filesystem. The image is CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod on the bundled QuenchWorks PostgreSQL (tududi 2.x has no SQLite). At start the image migrates
the database under a lock and creates the first user. The session secret and that user's password are generated and
kept across upgrades.

## Install

```bash
helm install tasks oci://ghcr.io/quenchworks/charts/tududi --set admin.email=you@example.com \
  --set settings.TUDUDI_ALLOWED_ORIGINS=https://tasks.example.com --set-string settings.TUDUDI_TRUST_PROXY=true \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=tasks.example.com' \
  --set 'ingress.tls[0].hosts[0]=tasks.example.com' --set 'ingress.tls[0].secretName=tasks-tls'
```

Sign in as `admin.email` with the generated password:

```bash
kubectl get secret tasks-tududi -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

The image sets this user's password on every start, so change it in the Secret (or with `admin.password`), not in
the app.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.email` | `admin@example.com` | The first user; empty creates none (registration is off by default) |
| `admin.password` | `""` | Its password; generated if empty |
| `secret.existingSecret` | `""` | A Secret with `session-secret` and `admin-password` instead of a generated one |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*` |
| `persistence.size` | `2Gi` | Uploads and backups |
| `settings` | `{}` | More tududi variables: `TUDUDI_ALLOWED_ORIGINS` and `TUDUDI_TRUST_PROXY` (needed behind an Ingress), `DB_SSL`, `EMAIL_SMTP_*`, `TZ`, `DISABLE_TELEGRAM`, `DISABLE_SCHEDULER` |
| `ingress.*` | off | tududi has no TLS listener: terminate TLS at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/tududi \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
