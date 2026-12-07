# Quenchworks Koillection

Hardened [Koillection](https://github.com/koillection/koillection): a collection manager for books, records, figures
or anything else you collect, with custom fields, tags, wishlists, albums and statistics. The image runs the release
on Wolfi php-8.6-fpm and QuenchWorks' nginx, with upstream's import and scheduler Messenger workers; it runs as uid
1001 and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install things oci://ghcr.io/quenchworks/charts/koillection
kubectl get secret things-koillection -o jsonpath='{.data.admin-password}' | base64 -d
```

The first start waits for PostgreSQL, migrates it, creates the API's JWT keypair on the volume, and creates the admin
user (`admin.username`, default `admin`) with the generated password. Upstream instead shows an open "first
connection" page that makes whoever reaches it first the admin; with the admin created at install that page is gone.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.username` / `admin.email` / `admin.password` | `admin` / derived / generated | The first admin, created while the database has no user |
| `secret.existingSecret` | empty | A Secret with `app-secret`, `jwt-passphrase` and `admin-password` instead of the generated one |
| `postgresql.enabled` | `true` | The bundled PostgreSQL (the catalog's postgresql chart) |
| `externalDatabase.*` | | Your own PostgreSQL or MySQL (`driver: pdo_mysql`) when the bundled one is off |
| `settings` | `{}` | More environment variables (TZ, CORS_ALLOW_ORIGIN, ...) |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | Uploaded images, the JWT keypair and the cache |

The scraper's headless-browser mode is not available: the image leaves Chromium out. Scrapers that fetch plain HTML
work.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/koillection \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
