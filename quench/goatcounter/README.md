# Quenchworks GoatCounter

Hardened [GoatCounter](https://www.goatcounter.com), privacy-friendly web analytics: a small tracking
script, no cookies and no personal data, with a dashboard of pages, referrers, browsers, sizes and
locations. The image is built from source and linked to Wolfi's SQLite; it runs as uid 1001 and is
CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install stats oci://ghcr.io/quenchworks/charts/goatcounter --set site.vhost=stats.example.com
kubectl get secret stats-goatcounter -o jsonpath='{.data.password}' | base64 -d   # user admin@example.com
```

GoatCounter answers only for `site.vhost`: route that host name to the Service (Ingress or Gateway)
and add the script to your pages:

```html
<script data-goatcounter="https://stats.example.com/count" async src="//stats.example.com/count.js"></script>
```

The chart creates the site and its superuser on the first start and keeps the password in step with
the Secret on every start. Without that step GoatCounter shows an open "create your first site" form,
and whoever submits it first becomes superuser.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `site.vhost` | `""` (required) | The host name the site answers on |
| `admin.email` | `admin@example.com` | The superuser's login |
| `admin.password`, `admin.existingSecret` | `""` | Its password, or a Secret with key `password` (empty: generated) |
| `database.existingSecret`, `database.key` | `""`, `url` | A PostgreSQL connection string (`postgresql+postgres://...`) instead of SQLite on the volume |
| `extraArgs` | `[]` | More `goatcounter serve` flags (`-public-port`, `-email-from`, `-smtp`) |
| `persistence.size` | `2Gi` | The SQLite database and GeoIP files |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |

On SQLite the chart runs one replica with the Recreate strategy. API tokens and more sites are made in
the web UI (Settings).

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/goatcounter \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
