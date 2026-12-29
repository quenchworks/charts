# Quenchworks Error Tracking Stack

[GlitchTip](https://glitchtip.com) with single sign-on, connected after one install: the errors of your apps in one place, sent with the
SDKs of Sentry. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. GlitchTip and Keycloak each
have their own PostgreSQL, and GlitchTip has a Valkey.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  errors:
    host: errors.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
```

```bash
helm install errors oci://ghcr.io/quenchworks/charts/error-tracking-stack -n errors --create-namespace -f values.yaml
kubectl get secret -n errors error-tracking-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://errors.example.com`, press **Keycloak**, and sign in with your address and that
password. Keycloak asks for a new one right away. You own the organization `Team`, which you can rename.

Without cert-manager, leave out its annotation and put your certificate into the Secret `glitchtip-tls` (`ingress.tlsSecretName`).

## Send the first error

Make a team and a project in GlitchTip. The project shows a DSN, the address with a key that your app sends its errors to. In Python:

```python
import sentry_sdk
sentry_sdk.init("https://<key>@errors.example.com/1")
```

The [SDKs of Sentry](https://docs.sentry.io/platforms/) for other languages take the same DSN. Your apps must reach the address of
GlitchTip, and trust its certificate.

## Add people

Add people in Keycloak, in the realm `errors`: `https://login.example.com/admin/master/console/#/errors/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n errors errors-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**Everybody in this realm can sign in** and joins the organization as a member, who sees the issues but cannot make projects. Give
somebody more rights in GlitchTip, under **Members**. Nobody can sign up without an account in Keycloak.

**Somebody who leaves:** switch the account off in Keycloak, and remove the person from the organization in GlitchTip. The first stops the
next sign-in, not a session that is open: that one lives for up to two weeks. The second takes the issues away at once.

**On a shared computer,** signing out of GlitchTip can leave you signed in to Keycloak. Close the browser too.

## When Keycloak does not answer

GlitchTip starts without Keycloak and goes on taking errors. The first person can then sign in with their address and this password:

```bash
kubectl get secret -n errors errors-glitchtip -o jsonpath='{.data.owner-password}' | base64 -d
```

This password works beside Keycloak, also for the admin pages at `/admin/`. When the first person leaves, hand over first: make somebody
else an owner under **Members**, and mark **Staff status** and **Superuser status** for them at `/admin/users/user/`. Then that person takes
the mark **Active** off the first account there, which ends its sessions and its password at once.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.errors.host` | `""` | The address of GlitchTip. Required |
| `global.errors.signInHost` | `""` | The address of Keycloak. Required |
| `global.errors.email` | `""` | The first person, who owns the organization. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `glitchtip.settings` | no sign-up | [Settings of GlitchTip](https://glitchtip.com/documentation/install). `EMAIL_URL` and `DEFAULT_FROM_EMAIL` for alerts by email |
| `glitchtip.openid.organization` | `Team` | The name of the organization that is made at the first start |
| `glitchtip.*` | | Values of the [GlitchTip chart](https://quench-works.com/charts/glitchtip/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `glitchtip`: Keycloak reads the realm of this
chart at the first start only, so that it never overwrites your people. Then restart Keycloak:
`kubectl rollout restart -n errors deployment/errors-keycloak`. The DSNs change with the address of GlitchTip, so your apps need the new
ones.

## Back up

Two databases belong together: `errors-postgresql` with the issues, projects and people, and `error-tracking-stack-keycloak-db` with the
accounts. The volume of GlitchTip holds uploaded source maps and debug files. Keep the Secrets of the namespace too.
