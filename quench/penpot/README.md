# Quenchworks Penpot

Hardened [Penpot](https://github.com/penpot/penpot): design and prototype in the browser, open source, for whole teams. The
backend and the web app are built from source, run as uid 1001 on read-only root filesystems, and are CVE-gated at build,
cosign-signed and pinned by digest.

One Pod runs both parts. PostgreSQL and Valkey come with the chart, and a volume keeps the uploaded images and fonts.

## Install

```bash
helm install design oci://ghcr.io/quenchworks/charts/penpot -n penpot --create-namespace \
  --set publicURL=https://design.example.com \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=design.example.com' \
  --set 'ingress.tls[0].hosts[0]=design.example.com' --set 'ingress.tls[0].secretName=design-tls'
```

To try it without an Ingress, leave out all of these settings and open http://localhost:9001 after:

```bash
kubectl port-forward -n penpot svc/design-penpot 9001:8080
```

**Create your account first, then close the registration** with `registration.enabled=false`. Until then, anybody who can
open the address can make an account.

## Sign in with your own accounts

Penpot signs people in through any OpenID Connect server. Register the callback `https://design.example.com/api/auth/oidc/callback`
there, put `PENPOT_OIDC_CLIENT_SECRET` into a Secret, and set:

```yaml
extraEnvVarsSecret: penpot-oidc
flags: [enable-login-with-oidc, enable-oidc-registration, disable-login-with-password]
registration:
  enabled: false                  # nobody without an account on your server gets in
settings:
  PENPOT_OIDC_CLIENT_ID: penpot
  PENPOT_OIDC_BASE_URI: https://login.example.com/realms/company/   # with the slash at the end
```

**If your sign-in server has a private address, name it in `PENPOT_SSRF_ALLOWED_HOSTS`** (`login.example.com`). Penpot refuses
to contact private addresses otherwise, and the sign-in fails. Penpot looks for the server once, at its start.

[design-stack](https://quench-works.com/charts/design-stack/) installs Penpot and Keycloak, connected like this.

## What is missing

**Export to PNG, SVG and PDF does not work yet.** Penpot renders these files with a separate service that needs a full
Chromium. The Chromium that we can build from has open CVEs, so we do not ship it. Design files (`.penpot`) come from the
backend and are not affected.

The admin console and the MCP server, two more optional services of Penpot, are not in this chart either.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `publicURL` | `http://localhost:9001` | The address people open. With https, the login cookie is a secure one. May contain a template |
| `registration.enabled` | `true` | Anybody can create an account. Turn it off after yours is made |
| `smtp.*` | off | E-mail for invitations, address checks and forgotten passwords |
| `flags` | `[]` | More [feature flags](https://help.penpot.app/technical-guide/configuration/), such as `enable-login-with-oidc` |
| `settings` | `{}` | More settings for the backend as environment variables |
| `extraEnvVarsSecret` | `""` | The same from a Secret, for example `PENPOT_OIDC_CLIENT_SECRET` |
| `secret.existingSecret` | `""` | A Secret with `secret-key` instead of the generated one |
| `persistence.size` | `10Gi` | The volume for uploads |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*` |
| `valkey.enabled` | `true` | The bundled Valkey; or `externalRedis.existingSecret` with the whole address |
| `ingress.*` | off | Penpot has no TLS listener: terminate TLS at the Ingress, and allow large uploads there |

The chart runs one Pod, because its volume can be used by one node at a time. Penpot's anonymous usage reports are off.

**Google Fonts and the design templates** come from the internet through the web app's own server, so the browsers of your
team do not contact Google. Without internet access, add the flag `enable-air-gapped-conf`.

## Back up

Back up the PostgreSQL database and the volume `/opt/data/assets` together: the database holds the designs, the volume the
images and fonts in them. Keep the Secret with `secret-key` too.

## Verify the images

```bash
for i in penpot-backend penpot-frontend; do
  cosign verify ghcr.io/quenchworks/images/$i \
    --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com
done
```
