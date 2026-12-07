# Quenchworks Flarum

Hardened [Flarum](https://github.com/flarum/framework): forum and community discussion software with tags, mentions,
likes, moderation and private messages. The image runs flarum/core with the bundled extensions on Wolfi php-8.5-fpm and
QuenchWorks' nginx; it runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install forum oci://ghcr.io/quenchworks/charts/flarum --set url=https://forum.example.com
kubectl get secret forum-flarum -o jsonpath='{.data.admin-password}' | base64 -d
```

The first start waits for PostgreSQL and runs Flarum's installer: the database, the admin user (`admin.username`,
default `admin`, with the generated password) and the default extensions. Later starts rewrite config.php from the
chart's values (URL and database), run the migrations and republish the assets, so an upgrade is a `helm upgrade`.

Set `url` to the address people use: Flarum builds absolute links and asset URLs from it.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `url` | `http://<fullname>.<namespace>:8080` | The forum's public URL |
| `title` | `Flarum` | The forum title at install |
| `admin.username` / `admin.email` / `admin.password` | `admin` / `admin@example.com` / generated | The admin created at install |
| `secret.existingSecret` | empty | A Secret with `admin-password` instead of the generated one |
| `postgresql.enabled` | `true` | The bundled PostgreSQL (the catalog's postgresql chart) |
| `externalDatabase.*` | | Your own MySQL, MariaDB or PostgreSQL when the bundled one is off |
| `settings` | `{}` | More environment variables |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | config.php, extend.php, storage and the compiled assets |

Mail goes to the log until a mail driver is set in the admin panel; the image has no sendmail, so pick SMTP.
Extensions beyond the bundled ones need Composer and are not installable into the read-only image.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/flarum \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
