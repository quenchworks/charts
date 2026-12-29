# Quenchworks Share Stack

[Zipline](https://github.com/diced/zipline) with single sign-on, connected after one install: upload files and screenshots, from the browser
or from ShareX and Flameshot, and share them with a short link. People sign in with the accounts of a
[Keycloak](https://www.keycloak.org) that comes along. Zipline and Keycloak each have their own PostgreSQL.

Everybody who has the link of a file can open it, without an account. That is what Zipline is for.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  share:
    host: share.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 100m     # the largest upload in one request
```

```bash
helm install files oci://ghcr.io/quenchworks/charts/share-stack -n share --create-namespace -f values.yaml
kubectl get secret -n share share-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://share.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**Zipline must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Zipline the certificate of your authority before the install:

```bash
kubectl create namespace share
kubectl create secret generic share-stack-ca -n share --from-file=ca.crt
```

If you add it later, restart Zipline. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`share-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `share`: `https://login.example.com/admin/master/console/#/share/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n share files-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Zipline makes the account at the first sign-in, with the username of Keycloak.

**Make yourself an admin of Zipline.** Everybody who comes from Keycloak starts as a normal user, you too. Zipline also has the account
`admin`, which signs in at `https://share.example.com/auth/login?local=true` with this password:

```bash
kubectl get secret -n share files-zipline -o jsonpath='{.data.password}' | base64 -d
```

Sign in with it after your own first sign-in, and give your account the role Admin under **Users**.

**Somebody who leaves:** switch the account off in Keycloak, and delete the person under **Users** in Zipline. Without the second step
the upload token of that person goes on working, and so does an open session.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.share.host` | `""` | The address of Zipline. Required |
| `global.share.signInHost` | `""` | The address of Keycloak. Required |
| `global.share.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `zipline.settings.*` | | More [settings of Zipline](https://zipline.diced.sh/docs/config) |
| `zipline.persistence.size` | `10Gi` | The uploaded files |
| `zipline.*` | | Values of the [Zipline chart](https://quench-works.com/charts/zipline/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `zipline`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n share deployment/files-keycloak`.

## Back up

Three things belong together: the volume of Zipline (`files-zipline`, the uploaded files), its database `files-postgresql`, and the
database `share-stack-keycloak-db` with the accounts. Keep the Secrets of the namespace too: Zipline signs its sessions with one, and
Keycloak knows the client secret in `share-stack`.
