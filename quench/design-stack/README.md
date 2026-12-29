# Quenchworks Design Stack

[Penpot](https://penpot.app) with single sign-on, connected after one install: your team designs and prototypes in the
browser and signs in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Each has its own
PostgreSQL, and Penpot has its Valkey.

Without this chart, somebody has to make a client in Keycloak, copy its secret into Penpot, and find the setting that lets
Penpot contact a sign-in server with a private address.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  design:
    host: design.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 350m   # large images and design files
```

```bash
helm install studio oci://ghcr.io/quenchworks/charts/design-stack -n design --create-namespace -f values.yaml
kubectl get secret -n design design-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://design.example.com` and sign in with your address and that
password. Keycloak asks for a new one right away.

Without cert-manager, put your certificate into the Secret `design-tls` (`ingress.tlsSecretName`). It can be from your own
certificate authority: Penpot talks to Keycloak inside the cluster and does not check it.

## Add your team

Add people in Keycloak, in the realm `design`: `https://login.example.com/admin/master/console/#/design/users`. The admin of
Keycloak is `admin`, with this password:

```bash
kubectl get secret -n design studio-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**Only people with an account in Keycloak get in.** Penpot's own registration and its password form are off. At the first
visit, Penpot makes an account with a private team; invite people to a shared team in Penpot.

**Without a mail server, nobody gets an invitation by e-mail.** Set `penpot.smtp.*` for Penpot. Keycloak needs one too before
people can reset a forgotten password: in the realm settings, under Email.

## What is missing

**Export to PNG, SVG and PDF does not work yet,** as in the [Penpot chart](https://quench-works.com/charts/penpot/): it needs a
full Chromium, and the one that we can build from has open CVEs.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `global.design.host` | `""` | The address of Penpot. Required |
| `global.design.signInHost` | `""` | The address of Keycloak. Required |
| `global.design.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `penpot.*` | | Values of the [Penpot chart](https://quench-works.com/charts/penpot/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `penpot`: Keycloak reads the realm
of this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n design deployment/studio-keycloak`.

## Back up

Back up both databases together: `studio-postgresql` has the designs, `design-stack-keycloak-db` the people. The volume
`studio-penpot` has the images and fonts. Keep the Secrets of the namespace too: Keycloak knows the client secret in
`design-stack`, and a new one would lock everybody out.
