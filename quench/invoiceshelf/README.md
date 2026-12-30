# Quenchworks InvoiceShelf

Hardened [InvoiceShelf](https://github.com/InvoiceShelf/InvoiceShelf): invoices, estimates, payments and expenses for freelancers and
small companies, with PDFs, recurring invoices and a portal for your customers. The image is built from source and runs on Wolfi with
PHP 8.5 and QuenchWorks' nginx, as uid 1001. It is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install billing oci://ghcr.io/quenchworks/charts/invoiceshelf -n billing --create-namespace \
  --set admin.email=you@example.com --set appURL=https://invoices.example.com \
  --set company.name="Example GmbH" --set company.country=DE --set company.currency=EUR --set company.timezone=Europe/Berlin
kubectl get secret -n billing billing-invoiceshelf -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `billing-invoiceshelf` on port 8080, and sign in with your address and that password. Then
add your address, tax IDs and logo under Settings, Company.

**Choose the currency now.** InvoiceShelf does not let you change it after the first invoice.

**The sign-in works only at the address in `appURL`.** Leave it empty to try InvoiceShelf at `http://localhost:8080` with
`kubectl port-forward`.

**The setup pages are never open.** In InvoiceShelf itself the first visitor sets it up, and the pages open again while the database
does not answer. This chart sets it up before the server takes its first request, and the image keeps the pages closed.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appURL` | `""` | The address people open. With https the session cookie is sent over https only |
| `admin.name`, `admin.email`, `admin.password` | `admin`, `admin@example.com`, generated | The first admin, read once |
| `company.name`, `.country`, `.currency`, `.timezone` | `My company`, `US`, `USD`, `UTC` | Your company, read once |
| `appKey.value`, `appKey.existingSecret` | generated | APP_KEY (`base64:` + 32 bytes), kept across upgrades |
| `settings` | `{}` | More environment variables: `MAIL_*`, `PDF_DRIVER`, `GOTENBERG_*`, `TRUSTED_PROXIES`, `DB_*` |
| `extraEnvVarsSecret` | `""` | A Secret with the variables that nobody should read, such as `DB_PASSWORD` |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | SQLite database, uploads, backups and sessions |

## PostgreSQL, MySQL or MariaDB

SQLite on the volume is the default. For a database server, make a Secret with the key `DB_PASSWORD` and set:

```yaml
settings:
  DB_CONNECTION: pgsql   # or mysql, or mariadb
  DB_HOST: postgresql
  DB_PORT: "5432"
  DB_DATABASE: shelf
  DB_USERNAME: invoices
extraEnvVarsSecret: invoiceshelf-db
```

Every image is tested on SQLite, PostgreSQL and MariaDB. Choose before you start: the chart does not move data between databases.

## Behind a proxy

InvoiceShelf believes `X-Forwarded-*` headers from private networks only (upstream believes everybody). If your proxy has a public
address, or your Pods use `100.64.0.0/10`, name it: `settings.TRUSTED_PROXIES: "100.64.0.0/10"`.

## Recurring invoices

The image runs InvoiceShelf's scheduler every minute, so recurring invoices and overdue marks need no cron job.

## Backups

InvoiceShelf makes backups under Settings, Backup: the database and your uploads in one zip file. The default disk is the volume itself,
so download them, or add an S3 disk under Settings, File Disk. Keep the Secret `billing-invoiceshelf` with the APP_KEY too.

`helm uninstall` leaves the volume and that Secret in place, so a new install under the same name goes on with the old data.

## Not included

- **The in-app updater is off.** Update with a new chart version.
- **Imagick** is not in the image. Pictures go through GD.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/invoiceshelf \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
