# InvenTree

[InvenTree](https://inventree.org), parts and stock management for workshops and makers: suppliers, bills of materials,
builds, orders, barcodes, labels and PDF reports. It runs on the bundled PostgreSQL and Valkey, with a background worker.
QuenchWorks builds the image from source, checks it for known CVEs, signs it with cosign and pins it by digest.

## Install

```sh
helm install inventree oci://ghcr.io/quenchworks/charts/inventree
kubectl get secret inventree-inventree -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward svc/inventree-inventree 8080:8080
```

Open http://localhost:8080/ and sign in as `admin`. An init container applies the migrations, collects the static files
and creates the admin user when it is missing. It never sets a changed password back.

## Behind an Ingress

InvenTree refuses requests for any host name other than the one in `site.url`, so set it first.

```yaml
site:
  url: https://parts.example.com
ingress:
  enabled: true
  className: nginx
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: 100m
  hosts:
    - host: parts.example.com
      paths: [{ path: /, pathType: Prefix }]
  tls:
    - hosts: [parts.example.com]
      secretName: parts-tls
```

With an `https` address the session cookie is sent over TLS only, and `X-Forwarded-Proto` from the Ingress is used.

## Uploaded files

Caddy runs beside the web server. It serves the static files, and it asks InvenTree whether the visitor is signed in
before it sends anything from `/media/`. Those files are always sent as downloads.

## Values

| Key | Default | Meaning |
|---|---|---|
| `site.url` | `http://localhost:8080` | The address people open, with its scheme. |
| `admin.user`, `.email`, `.password` | `admin`, generated | The first administrator, created when missing. |
| `settings` | `{}` | InvenTree's own `INVENTREE_*` variables: mail, time zone, sign-in, limits. |
| `plugins.enabled` | `false` | Run the plugins in `plugins/` on the data volume. They have all of InvenTree's rights. |
| `secret.existingSecret` | `""` | Secret with `admin-password` and `secret-key`. |
| `postgresql.enabled` / `externalDatabase.*` | bundled | PostgreSQL. |
| `valkey.enabled` / `externalRedis.*` | bundled | Shared cache. Without either, each process keeps its own. |
| `persistence.*` | 10Gi RWO | Uploaded files, reports, static files, plugins, backups. Web and worker share it: use ReadWriteMany across nodes. |
| `worker.replicaCount`, `.processes` | `1`, `2` | The background worker: reports, labels, mail, stock checks. |
| `gunicorn.workers` | `2` | Web processes with 4 threads each. |
| `proxy.maxBodySize` | `100MB` | Largest upload. |

Mail:

```yaml
settings:
  INVENTREE_EMAIL_HOST: smtp.example.com
  INVENTREE_EMAIL_PORT: 587
  INVENTREE_EMAIL_USERNAME: inventree
  INVENTREE_EMAIL_TLS: true
  INVENTREE_EMAIL_SENDER: inventree@example.com
extraEnvVarsSecret: inventree-mail   # INVENTREE_EMAIL_PASSWORD
```

## API clients

InvenTree 1.8 switches the user name and password off for API clients in new installations. Make a token for them in the
web interface. To allow passwords again:

```yaml
settings:
  INVENTREE_AUTH_METHODS: '{"basic": true}'
```

## Backup

Uninstalling keeps the volume and the Secret. Back up the PostgreSQL database and the data volume together. The Secret's
`secret-key` signs sessions and tokens.

## What the image leaves out

pip and uv: the packages are read-only, so the "install plugin" form in the web interface does not work. Put a plugin's
folder into `plugins/` on the data volume instead. The MariaDB command line client is not there either, so InvenTree's own
backup command works with PostgreSQL only.
