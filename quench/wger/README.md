# Quenchworks wger

Hardened [wger](https://github.com/wger-project/wger): a self-hosted workout, fitness, nutrition and weight tracker
with an exercise database and the REST API the wger mobile app talks to. The image builds the Django app and its npm
assets (Bootstrap, htmx, the React components) from source, rebuilds every Rust extension (nh3, lingua,
pydantic-core, rpds-py) so their crates are scanned, and serves the static files itself (whitenoise) along with the
uploaded media. It runs as uid 1001 on a read-only root filesystem and is CVE-gated at build, cosign-signed and
pinned by digest.

The chart runs one pod on the bundled QuenchWorks PostgreSQL. The first start migrates the database and loads the
exercise fixtures; `SECRET_KEY` and the admin password are generated, and the shipped default password
(`adminadmin`) is never kept. The JWT keypair for the app API is generated once onto the data volume.

## Install

```bash
helm install fit oci://ghcr.io/quenchworks/charts/wger \
  --set siteUrl=https://fit.example.com \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=fit.example.com' \
  --set 'ingress.tls[0].hosts[0]=fit.example.com' --set 'ingress.tls[0].secretName=fit-tls'
kubectl get secret fit-wger -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

Sign in as `admin` with that password.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `siteUrl` | `""` | The public URL: `SITE_URL` and `CSRF_TRUSTED_ORIGINS` (needed behind an Ingress) |
| `admin.password` | generated | The `admin` password, set on the first start |
| `secret.existingSecret` | `""` | A Secret with `secret-key` and `admin-password` instead of generated ones |
| `persistence.size` | `5Gi` | One volume for the uploaded media and the JWT keypair |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*` |
| `settings` | `{}` | More wger variables: `ALLOW_REGISTRATION`, `ALLOW_GUEST_USERS`, `TIME_ZONE`, `ENABLE_EMAIL`, `GUNICORN_CMD_ARGS` |
| `ingress.*` | off | wger has no TLS listener: terminate TLS at the Ingress |

Registration and guest users are on by default, as upstream ships them. Set `settings.ALLOW_REGISTRATION` and
`settings.ALLOW_GUEST_USERS` to `"False"` for a private instance. Celery (background exercise and ingredient syncs)
is off.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/wger \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
