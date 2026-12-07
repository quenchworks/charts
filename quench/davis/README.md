# Quenchworks Davis

Hardened [Davis](https://github.com/tchapi/davis): a CalDAV and CardDAV server on sabre/dav with a web admin for
users, calendars, address books and delegation. The image runs the release on Wolfi php-8.5-fpm and QuenchWorks'
nginx, with the vendored Symfony and twig packages raised to their fixed patch releases; it runs as uid 1001 and
is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install dav oci://ghcr.io/quenchworks/charts/davis
kubectl get secret dav-davis -o jsonpath='{.data.admin-password}' | base64 -d   # web admin, login admin
```

Sign in to the web admin and create DAV users there; each gets a default calendar and address book. Clients
connect to `/dav/` (or discover it from `/.well-known/caldav`). The database migrations run on every start.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.login`, `admin.password` | `admin`, generated | The web admin login, kept in the Secret |
| `appSecret` | generated | Symfony's APP_SECRET, kept in the Secret |
| `authMethod` | `Basic` | HTTP auth for clients: `Basic` (use it with TLS) or `Digest` |
| `database.url` / `database.existingSecret` | empty | Empty: SQLite on the volume. Else a Doctrine URL, with `database.driver` (`mysql` or `pgsql`) |
| `mailer.dsn` | empty | Invitation and reminder mail (empty: off) |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | The SQLite database, cache and logs |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/davis \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
