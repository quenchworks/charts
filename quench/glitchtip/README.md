# Quenchworks GlitchTip

Hardened [GlitchTip](https://glitchtip.com): error tracking that accepts the Sentry SDKs, with performance
monitoring, uptime checks and logs. The image builds the Django backend and the Angular frontend from their source
tags; the Rust extensions are rebuilt with `cargo auditable` so the scan sees their crates. It runs as uid 1001 on a
read-only root filesystem and is CVE-gated at build, cosign-signed and pinned by digest. Five findings in the `zip`
crate under the debug-file parser (no fixed 7.x release, the vulnerable readers are not compiled in or not called)
are documented in a VEX statement.

The chart runs on the bundled QuenchWorks PostgreSQL and Valkey and generates Django's `SECRET_KEY`. One process
serves the API and the web app and runs the task worker and scheduler; it migrates the database at start.

## Install

```bash
helm install errors oci://ghcr.io/quenchworks/charts/glitchtip \
  --set url=https://errors.example.com \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=errors.example.com' \
  --set 'ingress.hosts[0].paths[0].path=/' --set 'ingress.hosts[0].paths[0].pathType=Prefix' \
  --set 'ingress.tls[0].hosts[0]=errors.example.com' --set 'ingress.tls[0].secretName=errors-tls'
```

Open it and sign up; the first account owns its organization. Then set `settings.ENABLE_USER_REGISTRATION: "false"`
to close sign-up (invitations still work). Point your Sentry SDKs at the DSN a project shows.

## Sign-in with OpenID Connect

GlitchTip keeps its sign-in providers in the database, and upstream has you add them by hand. The chart writes one from your values:

```yaml
url: https://errors.example.com
settings:
  ENABLE_USER_REGISTRATION: "false"
openid:
  enabled: true
  id: sso
  name: Company login
  serverUrl: https://login.example.com/realms/main   # the issuer
  clientId: glitchtip
  existingSecret: glitchtip-openid                   # key client-secret
  organization: Team
  owner:
    uid: 0f3c1f0e-0000-4000-8000-000000000001        # the "sub" of this person at the provider
    email: you@example.com
```

Register `https://errors.example.com/accounts/oidc/sso/login/callback/` as the redirect address at the provider.

**Everybody whom the provider lets in joins the organization** as a member, also when sign-up is closed. Limit who may use the client at
the provider if that is too many. The owner is set before GlitchTip answers, and is its superuser too; without `openid.owner`, the first
person who signs in owns the organization. When the provider does not answer, the owner can use the password in the Secret of the release
(key `owner-password`).

The [error-tracking-stack](https://quench-works.com/charts/error-tracking-stack/) is this with a Keycloak, ready after one install.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `url` | `http://localhost:8000` | `GLITCHTIP_DOMAIN`: the address people and SDKs use (DSNs, email links, CORS) |
| `openid.*` | off | Sign-in with OpenID Connect, see above |
| `secret.existingSecret` | `""` | A Secret with `secret-key` instead of a generated one |
| `persistence.*` | 5Gi RWO | Uploads (debug files, source maps); a RWO volume switches the Deployment to Recreate |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.existingSecret` with a `DATABASE_URL` |
| `valkey.enabled` | `true` | The bundled Valkey; or `externalRedis.existingSecret` with a `VALKEY_URL`, or neither (PostgreSQL only) |
| `settings` | `{}` | More environment variables (`EMAIL_URL`, `DEFAULT_FROM_EMAIL`, `GLITCHTIP_MAX_EVENT_LIFE_DAYS`) |
| `ingress.*` | off | GlitchTip has no TLS listener: terminate TLS at the Ingress |

S3 cold storage loads DuckDB's httpfs and aws extensions, which the image does not ship: DuckDB downloads them into
`/tmp/duckdb` on first use, so that pod needs egress to extensions.duckdb.org.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/glitchtip \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
