# Quenchworks Homarr

Hardened [Homarr](https://github.com/homarr-labs/homarr): a dashboard for the services you run, with boards,
widgets, integrations (media servers, download clients, DNS filters, Kubernetes and more), users and groups. The
image builds the release from source with bun and turbo and runs it on Wolfi Node 24, behind nginx with an internal
Valkey; it runs as uid 1001 on a read-only root filesystem and is CVE-gated at build, cosign-signed and pinned by
digest.

## Install

```bash
helm install home oci://ghcr.io/quenchworks/charts/homarr
kubectl port-forward svc/home-homarr 7575:7575
```

Open http://localhost:7575 and the onboarding creates the first administrator. Until then anyone who reaches the
page can claim it, so finish onboarding before you expose the Service.

The chart generates AUTH_SECRET and SECRET_ENCRYPTION_KEY into the Secret `<release>-homarr` once and keeps it on
upgrade and uninstall. Back it up: the encryption key decrypts the integration credentials in the database.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `secret.existingSecret` | empty | A Secret with `auth-secret` and `secret-encryption-key` (64 hex) instead of the generated one |
| `trustedProxies` | `[]` | Proxy IPs or CIDRs whose X-Forwarded-For gives the client address |
| `externalRedis.host` / `.port` | empty / 6379 | An external Redis or Valkey instead of the one in the pod |
| `settings` | `{}` | More environment variables (TZ, AUTH_PROVIDERS and the AUTH_OIDC_* settings, LOG_LEVEL, ...) |
| `tls.enabled` | `false` | HTTPS on 7575 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | The SQLite database, the Valkey dump and trusted certificates |

## Upgrading from the upstream image

The database is the same SQLite file (`/appdata/db/db.sqlite`), so copy `/appdata` across. The internal cache is
Valkey, not Redis: it starts empty rather than loading a Redis 8 `dump.rdb`, which only holds cache data.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/homarr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
