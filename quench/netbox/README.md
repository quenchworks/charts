# NetBox

[NetBox](https://netboxlabs.com/oss/netbox/), the source of truth for network and data-center infrastructure: IPAM,
DCIM, circuits, virtualization, and a REST and GraphQL API. It runs on the bundled PostgreSQL and Valkey. The image is
built from source by QuenchWorks, CVE-gated, signed with cosign and pinned by digest.

## Install

```sh
helm install netbox oci://ghcr.io/quenchworks/charts/netbox
kubectl get secret netbox-netbox -o jsonpath='{.data.admin-password}' | base64 -d
```

An init container runs the migrations and creates the admin user on every start (both idempotent). The RQ worker runs
as its own Deployment.

## Values

| Key | Default | Meaning |
|---|---|---|
| `admin.user`, `.email`, `.password` | `admin`, generated | The first superuser, created when missing. |
| `externalAdmin.*` | none | A superuser who signs in with OpenID Connect, see below. |
| `allowedHosts` | `[]` | Extra host names (Ingress hosts). Service names and localhost are always allowed. |
| `extraConfig` | `""` | Python appended to the configuration: `CSRF_TRUSTED_ORIGINS`, SSO (`REMOTE_AUTH_*`, `SOCIAL_AUTH_*`), `PLUGINS`. |
| `secret.existingSecret` | `""` | Secret with `admin-password`, `secret-key`, `api-token-pepper` (50+ characters for each key). |
| `postgresql.enabled` / `externalDatabase.*` | bundled | PostgreSQL. |
| `valkey.enabled` / `externalRedis.*` | bundled | Redis for the task queue and the cache. |
| `persistence.*` | 2Gi RWO | Uploads. Web and worker share it: use ReadWriteMany across nodes. |
| `tls.enabled` | `false` | gunicorn serves HTTPS on 8080 (existing Secret, cert-manager, or a Helm-made CA). |
| `worker.enabled` | `true` | The RQ worker (background jobs, scripts, webhooks). |
| `metrics.enabled` | `false` | Prometheus metrics at `/metrics`. |

## Sign in with OpenID Connect

```yaml
allowedHosts: [netbox.example.com]
extraConfig: |
  import os
  REMOTE_AUTH_BACKEND = 'social_core.backends.open_id_connect.OpenIdConnectAuth'
  SOCIAL_AUTH_OIDC_OIDC_ENDPOINT = 'https://login.example.com/realms/company'
  SOCIAL_AUTH_OIDC_KEY = 'netbox'
  SOCIAL_AUTH_OIDC_SECRET = os.environ.get('OIDC_SECRET')
extraEnvVarsSecret: netbox-oidc     # with the key OIDC_SECRET
externalAdmin:
  uid: 2f4c0c52-6a5e-4b0e-9f0e-3b1f6f1f7c11   # the ID of this person at the provider
  username: you@example.com
  email: you@example.com
```

The redirect address for your provider is `https://netbox.example.com/oauth/complete/oidc/`. Everybody else who signs in gets an
account without permissions, until an admin gives them some. [NetBox Stack](https://quench-works.com/charts/netbox-stack/)
installs this together with Keycloak.

The secret key and the API token pepper are generated once and kept on upgrade. Changing the pepper voids every
v2 API token.
