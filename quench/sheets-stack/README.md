# Quenchworks Sheets Stack

[Grist](https://www.getgrist.com) with single sign-on, connected after one install: spreadsheets that are also a database, with column
types, relations, Python formulas, forms and an API. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes
along. Keycloak has its own PostgreSQL. Grist keeps its documents on its volume.

Nobody reads anything without a sign-in, and Grist's setup page is skipped: the first person is its admin. Everybody has a space of their
own and shares single documents or whole workspaces by e-mail address.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  sheets:
    host: sheets.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # imports and attachments
```

```bash
helm install office oci://ghcr.io/quenchworks/charts/sheets-stack -n sheets --create-namespace -f values.yaml
kubectl get secret -n sheets sheets-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://sheets.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**Grist restarts a few times at the first install.** It looks for Keycloak at its start and ends when nobody answers, so Kubernetes starts it
again until the sign-in works. If Grist restarts later while Keycloak is down, it waits in the same way.

**Grist must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Grist the certificate of your authority before the install:

```bash
kubectl create namespace sheets
kubectl create secret generic sheets-stack-ca -n sheets --from-file=ca.crt
```

If you add it later, restart Grist. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`sheets-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `sheets`: `https://login.example.com/admin/master/console/#/sheets/users`. Each needs an e-mail
address, with **Email verified** switched on: Grist refuses everybody else. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n sheets office-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Grist makes the account at the first sign-in. You can share a document with an address before that person has signed in.

**Somebody who leaves:** switch the account off in Keycloak, and remove the person under **Manage users** of every document, workspace and
team site that was shared. Without the second step an open session, or an API key that the person made, still reads and changes them.

## The boot key

Grist writes a boot key to its log. Whoever has it can sign in at `/boot` as the admin, without Keycloak, so think about who may read
the logs of this namespace.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.sheets.host` | `""` | The address of Grist. Required |
| `global.sheets.signInHost` | `""` | The address of Keycloak. Required |
| `global.sheets.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `grist.extraEnvVars` | `[]` | More [settings of Grist](https://github.com/gristlabs/grist-core#environment-variables). They win over those of the stack |
| `grist.*` | | Values of the [Grist chart](https://quench-works.com/charts/grist/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `grist`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n sheets deployment/office-keycloak`.

## Back up

The documents and the list of people and shares are in the volume of Grist, and the accounts in the database `sheets-stack-keycloak-db`. Back
up both together. Keep the Secrets of the namespace too: Keycloak knows the client secret in `sheets-stack`, and a new one would lock
everybody out.
