# Quenchworks HortusFox

Hardened [HortusFox](https://github.com/danielbrendel/hortusfox-web): a self-hosted plant care manager for a
household or team, with plants and their locations, care tasks, a calendar, an inventory, photos, chat and an
API. The image builds the release on Wolfi php-8.5-fpm behind QuenchWorks' nginx, with the PHP dependencies
from upstream's lock and the JS bundle rebuilt from source; it runs as uid 1001 with a read-only root, and is
CVE-gated at build, cosign-signed and pinned by digest. The chart bundles the QuenchWorks MariaDB chart by
default.

## Install

```bash
helm install plants oci://ghcr.io/quenchworks/charts/hortusfox --set admin.email=you@example.com
kubectl get secret plants-hortusfox -o jsonpath='{.data.admin-password}' | base64 -d   # sign in with admin.email
```

Each start writes the app's .env from the environment, waits for the database and migrates it. The first
start also creates the workspace settings and the admin, so there is no setup step in the browser.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.email`, `admin.password` | `admin@example.com`, generated password | The admin made on the first start. Change the password later in the UI |
| `workspace`, `language` | `My workspace`, `en` | The workspace name and default language, used when the settings are first created |
| `settings` | `{}` | More environment: SMTP_HOST, SMTP_PORT, SMTP_FROMADDRESS, SMTP_USERNAME, PHOTO_RESIZE_FACTOR_DEFAULT |
| `mariadb.enabled` | `true` | The bundled MariaDB (its own PVC); `false` uses `externalDatabase` |
| `externalDatabase.*` | | host, port, database, user, password or existingSecret (MySQL or MariaDB) |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | Photos, attachments, backups, exports, themes, logs and the migration state |

Back up the database and the data volume together: the volume records which migrations have run.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/hortusfox \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
