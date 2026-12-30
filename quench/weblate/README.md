# Weblate

[Weblate](https://weblate.org), web-based translation tied to Git: translators work in the browser, and Weblate commits
the files and pushes them back to your repository. It runs on the bundled PostgreSQL and Valkey, with a Celery worker
and beat. QuenchWorks builds the image from source, checks it for known CVEs, signs it with cosign and pins it by digest.

## Install

```sh
helm install weblate oci://ghcr.io/quenchworks/charts/weblate
kubectl get secret weblate-weblate -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward svc/weblate-weblate 8080:8080
```

Open http://localhost:8080/ and sign in as `admin`. An init container applies the migrations and creates the admin
user when it is missing. It never sets a changed password back.

## Behind an Ingress

```yaml
site:
  domain: translate.example.com
  https: true
ingress:
  enabled: true
  className: nginx
  hosts:
    - host: translate.example.com
      paths: [{ path: /, pathType: Prefix }]
  tls:
    - hosts: [translate.example.com]
      secretName: translate-tls
settings:
  WEBLATE_IP_PROXY_HEADER: HTTP_X_FORWARDED_FOR
```

`site.https` needs a proxy that sets `X-Forwarded-Proto`. Rate limits use the client address, so set
`WEBLATE_IP_PROXY_HEADER` only when the proxy overwrites that header.

## Repositories

Weblate accepts `https` and `ssh` addresses, and refuses private addresses unless you allow them. For a Git server in
your own network:

```yaml
settings:
  WEBLATE_VCS_PRIVATE_ALLOWLIST: gitea.git.svc.cluster.local
```

Weblate makes its SSH key in the web interface (Manage, SSH keys). It lives on the data volume.

## Values

| Key | Default | Meaning |
|---|---|---|
| `site.domain`, `site.https`, `site.title` | `localhost:8080`, `false`, `Weblate` | The address people open, used in links and mails. |
| `registrationOpen` | `false` | Let anybody make an account. |
| `admin.user`, `.email`, `.password` | `admin`, generated | The first administrator, created when missing. |
| `settings` | `{}` | Weblate's own variables: mail, sign-in, limits. |
| `extraConfig` | `""` | Python run after Weblate's settings. |
| `secret.existingSecret` | `""` | Secret with `admin-password` and `secret-key`. |
| `postgresql.enabled` / `externalDatabase.*` | bundled | PostgreSQL 15 or newer. |
| `valkey.enabled` / `externalRedis.*` | bundled | Cache and task queue. |
| `persistence.*` | 10Gi RWO | Repositories, keys, media, backups. Web and Celery share it: use ReadWriteMany across nodes. |
| `celery.worker`, `celery.beat` | on | Imports, commits, pushes, mail and backups; the scheduler. |
| `granian.workers`, `.threads` | `2`, `4` | Web processes, and threads in each. |

Mail:

```yaml
settings:
  WEBLATE_EMAIL_HOST: smtp.example.com
  WEBLATE_EMAIL_PORT: 587
  WEBLATE_EMAIL_HOST_USER: weblate
  WEBLATE_SERVER_EMAIL: weblate@example.com
  WEBLATE_DEFAULT_FROM_EMAIL: weblate@example.com
extraEnvVarsSecret: weblate-mail   # WEBLATE_EMAIL_HOST_PASSWORD
```

## Backup

Uninstalling keeps the volume and the Secret. Back up the PostgreSQL database and the data volume together: the
repositories are on the volume, the translations in progress are in the database.

## What the image leaves out

nginx and supervisor (granian serves the static files, and each role has its own Pod), and the legal pages of the hosted
service.
