# Quenchworks LinkAce

Hardened [LinkAce](https://www.linkace.org): your own archive of bookmarks, with tags, lists, notes, regular link checks, an API
and a bookmarklet. The image is built from source and runs on Wolfi with PHP 8.5 and QuenchWorks' nginx, as uid 1001. It is CVE-gated
at build, cosign-signed and pinned by digest.

## Install

```bash
helm install links oci://ghcr.io/quenchworks/charts/linkace -n links --create-namespace \
  --set admin.email=you@example.com --set appURL=https://links.example.com
kubectl get secret -n links links-linkace -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `links-linkace` on port 8080, and sign in with your address and that password.

**The setup pages are never open.** In LinkAce itself the first visitor becomes the admin. This chart makes the admin before the
server takes its first request.

**LinkAce answers only for the host in `appURL`** and its subdomains; everything else gets a 400. Leave `appURL` empty to try it at
`http://localhost:8080` with `kubectl port-forward`.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appURL` | `""` | The address people open. With https the session cookie is sent over https only |
| `admin.name`, `admin.email`, `admin.password` | `admin`, `admin@example.com`, generated | The first admin, made when there are no users |
| `appKey.value`, `appKey.existingSecret` | generated | APP_KEY (`base64:` + 32 bytes), kept across upgrades |
| `settings` | `{}` | More environment variables: `APP_TIMEZONE`, `MAIL_*`, `SSO_*`, `DB_*` |
| `extraEnvVarsSecret` | `""` | A Secret with the variables that nobody should read, such as `DB_PASSWORD` |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | SQLite database, sessions and cache |

## PostgreSQL or MySQL

SQLite on the volume is the default. For a database server, make a Secret with the key `DB_PASSWORD` and set:

```yaml
settings:
  DB_CONNECTION: pgsql   # or mysql, also for MariaDB
  DB_HOST: postgresql
  DB_PORT: "5432"
  DB_DATABASE: linkace
  DB_USERNAME: linkace
extraEnvVarsSecret: linkace-db
```

Every image is tested on SQLite, PostgreSQL and MariaDB. Choose before you start: the chart does not move data between databases.

## Single sign-on

LinkAce speaks OpenID Connect and knows Keycloak, authentik, Zitadel and others by name; see the `SSO_*` variables in
[its documentation](https://www.linkace.org/docs/v2/). A person who signs in this way gets the LinkAce account with the same e-mail
address. So the chart sets `SSO_REQUIRE_VERIFIED_EMAIL=true`, which LinkAce leaves off: your provider must have checked the address.

## Jobs and backups

The image runs LinkAce's scheduler: imports every minute, link checks every two hours. LinkAce's own daily backup is off, because it
would write into the volume that it protects. Back up the volume, or your database, and the Secret `<fullname>` with the APP_KEY.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/linkace \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
