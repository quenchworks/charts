# Quenchworks Document Stack

[Paperless-ngx](https://docs.paperless-ngx.com) with single sign-on, connected after one install: it reads, sorts and finds
your scanned documents, and people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Each
has its own PostgreSQL, and Paperless-ngx has its Valkey.

Without this chart, somebody has to make a client in Keycloak, copy its secret into a line of JSON for Paperless-ngx, and make
Keycloak send the groups that decide who is an admin.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  documents:
    host: docs.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 100m   # the largest document you upload
paperless-ngx:
  settings:
    PAPERLESS_TIME_ZONE: Asia/Amman
```

```bash
helm install office oci://ghcr.io/quenchworks/charts/document-stack -n documents --create-namespace -f values.yaml
kubectl get secret -n documents document-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://docs.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

Without cert-manager, put your certificate into the Secret `documents-tls` (`ingress.tlsSecretName`). It can be from your own
certificate authority: Paperless-ngx talks to Keycloak inside the cluster and does not check it.

## Add your team

Add people in Keycloak, in the realm `documents`: `https://login.example.com/admin/master/console/#/documents/users`. The admin
of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n documents office-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**The groups in Keycloak decide what people may do, at every sign-in:**

- `paperless-admins`: admins of Paperless-ngx. The first person is in it. Keep at least one person in it.
- `team`, and every other group: make a group with the same name in Paperless-ngx, under Settings, Users & Groups, and give it
  its permissions there. Whoever is in the group in Keycloak gets them.

**A new person without such a group can sign in but may do nothing.** And a group that you give somebody only in Paperless-ngx
is gone after their next sign-in: change groups in Keycloak.

## The other way in

The sign-in page offers Keycloak only. The Paperless-ngx chart also makes a local account `admin` with a generated password. It
still works for the API and for `/admin/`, so that you get in when Keycloak is down:

```bash
kubectl get secret -n documents office-paperless-ngx -o jsonpath='{.data.admin-password}' | base64 -d
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `global.documents.host` | `""` | The address of Paperless-ngx. Required |
| `global.documents.signInHost` | `""` | The address of Keycloak. Required |
| `global.documents.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `paperless-ngx.*` | | Values of the [Paperless-ngx chart](https://quench-works.com/charts/paperless-ngx/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `paperless`: Keycloak reads the
realm of this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n documents deployment/office-keycloak`.

## Back up

The documents are in the volume `office-paperless-ngx`, what Paperless-ngx knows about them in the database
`office-postgresql`, and the people in `document-stack-keycloak-db`. Back up all three together. Keep the Secrets of the
namespace too: Keycloak knows the client secret in `document-stack`, and a new one would lock everybody out.
