# Quenchworks EspoCRM

Hardened [EspoCRM](https://www.espocrm.com): contacts, accounts, sales, support cases, e-mail, calendars and a REST API. The image is built
from source and runs on Wolfi with PHP 8.4 and QuenchWorks' nginx, as uid 1001. It is CVE-gated at build, cosign-signed and pinned by
digest. PostgreSQL comes with the chart.

## Install

```bash
helm install crm oci://ghcr.io/quenchworks/charts/espocrm -n crm --create-namespace \
  --set siteUrl=https://crm.example.com
kubectl get secret -n crm crm-espocrm -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `crm-espocrm` on port 8080, and sign in as `admin` with that password.

**There is no web installer.** Upstream's lets the first visitor choose the database and the admin, until somebody has finished it. This
image does not contain it: EspoCRM installs itself before the server takes its first request.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `siteUrl` | `""` | The address people open; it is in links and mails |
| `admin.username`, `admin.password` | `admin`, generated | The first admin, made when no user has this name |
| `postgresql.enabled` | `true` | The bundled PostgreSQL |
| `externalDatabase.*` | | Your own PostgreSQL, MariaDB or MySQL (`platform: Mysql`), with `postgresql.enabled=false` |
| `settings` | `{}` | EspoCRM settings as `ESPOCRM_CONFIG_<NAME>` |
| `extraEnvVarsSecret` | `""` | A Secret with settings that nobody should read |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | Uploads, the configuration with its keys, customizations and extensions |

```yaml
settings:
  ESPOCRM_CONFIG_TIME_ZONE: Europe/Berlin          # timeZone
  ESPOCRM_CONFIG_DEFAULT_CURRENCY: EUR             # defaultCurrency
  ESPOCRM_CONFIG_IP_ADDRESS_SERVER_PARAM: HTTP_X_REAL_IP
```

A setting from here is written at every start, over a change in the UI. Mail servers are set in the UI.

**Behind an Ingress**, EspoCRM sees everybody at the address of the controller, and its limit on failed sign-ins counts them together. The
last line above takes the address from the header `X-Real-IP`, which ingress-nginx sets. Use it only when nobody can reach the Service
past the Ingress, because a client can send that header too.

## Good to know

- **Scheduled jobs** (mails, reminders, cleanup) run in the same pod. You need no cron job.
- **Live updates** over WebSocket are not in this image: they need a PHP extension that Wolfi does not have. The page asks the server for
  news from time to time instead.
- **Upgrades** come with a new image, which migrates the database at its start. The upgrade in the admin page cannot write to the image,
  and the notice about new versions is off.
- **Extensions** go to the volume. Old ones that write to `application/Espo/Modules` cannot be installed.

## Backups

Back up the database and the volume. The volume has the key that decrypts stored mail passwords. An uninstall keeps the volumes and the
Secret `<fullname>`.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/espocrm \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
