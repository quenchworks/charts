# Quenchworks Library Stack

[Kavita](https://www.kavitareader.com) with single sign-on, connected after one install: your books, comics and manga in the browser, with
the page where you stopped. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along, and roles in
Keycloak decide who sees which library.

## Install

You need two addresses, an Ingress controller, one certificate for both addresses, and a volume with your books. With ingress-nginx and
cert-manager:

```yaml
# values.yaml
global:
  library:
    host: books.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
kavita:
  media:
    existingClaim: my-books
```

```bash
helm install library oci://ghcr.io/quenchworks/charts/library-stack -n library --create-namespace -f values.yaml
kubectl get secret -n library library-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://books.example.com`, press **Keycloak**, and sign in with your address and that
password. Keycloak asks for a new one right away. You are the admin of Kavita, with the account name `admin`: add `/media`, or folders in
it, as a library. Kavita cannot change your files, because the volume is mounted read-only.

**Kavita must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Kavita the certificate of your authority before the install:

```bash
kubectl create namespace library
kubectl create secret generic library-stack-ca -n library --from-file=ca.crt
```

If you add it later, restart Kavita. Leave out the annotation of cert-manager and put the certificate itself into the Secret `kavita-tls`
(`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `library`: `https://login.example.com/admin/master/console/#/library/users`. Each needs an e-mail
address, with **Email verified** switched on. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n library library-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Everybody new joins the group `Readers`, which may sign in. **A new person sees no library until a role gives it:**

1. For the library `Comics`, make the realm role `library-Comics` in Keycloak.
2. Give the role to the group `Readers`, and everybody sees the library, or to single people or a group of your own.

The roles `Download` and `Admin` work the same way. Kavita reads the roles at each sign-in, and again every few minutes while somebody is
signed in. Do not change rights in Kavita: the roles from Keycloak replace them.

**Somebody who leaves:** switch the account off in Keycloak. That stops the next sign-in, and an open session ends within a few minutes,
when Kavita asks Keycloak again. Reader apps use a key instead of the sign-in, so delete the person in Kavita too.

## When Keycloak does not answer

Kavita starts without Keycloak, and people who are signed in can go on reading. The admin can sign in with the name `admin` and this
password:

```bash
kubectl get secret -n library library-kavita -o jsonpath='{.data.admin-password}' | base64 -d
```

This password works beside Keycloak. When the first person leaves, give somebody else the role `Admin` in Keycloak, switch the first
account off there, and set a new password for `admin` in Kavita. The account `admin` stays tied to the first person.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.library.host` | `""` | The address of Kavita. Required |
| `global.library.signInHost` | `""` | The address of Keycloak. Required |
| `global.library.email` | `""` | The first person, who is the admin of Kavita. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `kavita.media.existingClaim` | `""` | The volume with your books |
| `kavita.*` | | Values of the [Kavita chart](https://quench-works.com/charts/kavita/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `kavita`: Keycloak reads the realm of this
chart at the first start only, so that it never overwrites your people. Then restart Keycloak:
`kubectl rollout restart -n library deployment/library-keycloak`.

## Back up

The volume of Kavita holds its database, covers and settings, and `library-stack-keycloak-db` holds the accounts. Back up your books and
the Secrets of the namespace too.
