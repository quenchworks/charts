# Quenchworks Solidtime

Hardened [Solidtime](https://www.solidtime.io): time tracking for freelancers and teams, with projects, tasks, clients, tags, billable
rates, reports, imports from other trackers and an API. The image is built from source and runs on Wolfi with PHP 8.3 and QuenchWorks'
nginx, as uid 1001. It is CVE-gated at build, cosign-signed and pinned by digest. PostgreSQL comes with the chart.

## Install

```bash
helm install time oci://ghcr.io/quenchworks/charts/solidtime -n time --create-namespace \
  --set admin.email=you@example.com --set appURL=https://time.example.com
kubectl get secret -n time time-solidtime -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `time-solidtime` on port 8080, and sign in with your address and that password.

**Sign-up is closed.** The chart makes the first admin before the server takes its first request, and the admin invites the others. The
first admin also opens the admin panel at `/admin`; `SUPER_ADMINS` in `settings` names other addresses for it.

**Solidtime answers only for the host in `appURL`** and its subdomains; everything else gets a 400. Leave `appURL` empty to try it at
`http://localhost:8080` with `kubectl port-forward`.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appURL` | `""` | The address people open. With https, links and the session cookie are https only |
| `admin.name`, `admin.email`, `admin.password` | `Admin`, `admin@example.com`, generated | The first admin, made when there are no users |
| `admin.timezone`, `admin.currency` | `UTC`, `EUR` | Time zone of the admin, currency of the first organization |
| `appKey.value`, `appKey.existingSecret` | generated | APP_KEY (`base64:` + 32 bytes), kept across upgrades |
| `postgresql.enabled` | `true` | The bundled PostgreSQL |
| `externalDatabase.*` | | Your own PostgreSQL, with `postgresql.enabled=false` |
| `settings` | `{}` | More environment variables |
| `extraEnvVarsSecret` | `""` | A Secret with the variables that nobody should read, such as `MAIL_PASSWORD` |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | Uploads, exports and the keys that sign API tokens |

## Mail, PDF and proxies

```yaml
settings:
  MAIL_HOST: smtp.example.com
  MAIL_PORT: "587"
  MAIL_FROM_ADDRESS: time@example.com
  GOTENBERG_URL: http://gotenberg:3000
  TRUSTED_PROXIES: 10.0.0.0/8
```

- **Mail:** without `MAIL_HOST` Solidtime sends no mails, so invitations and forgotten passwords do not reach anybody.
- **PDF:** PDF exports need a [Gotenberg](https://gotenberg.dev) server. CSV, XLSX and ODS work without it. The release gate does not test PDF.
- **Proxies:** set `TRUSTED_PROXIES` to the addresses of your Ingress controller. Without it Solidtime sees everybody at the address of
  the controller, and the limit on sign-in attempts counts them together.

## What it does not send

Solidtime can report the address of your server and the number of users, projects and time entries to its makers twice a day, and ask
them for new versions. Both are off in this image.

## Backups

Back up the PostgreSQL database, the volume, and the Secret `<fullname>` with the APP_KEY. An uninstall keeps the volumes and that Secret.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/solidtime \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
