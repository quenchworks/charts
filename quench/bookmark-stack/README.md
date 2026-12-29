# Quenchworks Bookmark Stack

[Karakeep](https://karakeep.app) with single sign-on, connected after one install: links, notes and saved pages with full-text search, and
people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Keycloak has its own PostgreSQL. Karakeep
keeps its data on its volume, and Meilisearch does the search.

Karakeep has no passwords of its own here, and its page goes straight to Keycloak. Everybody has their own bookmarks.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  bookmarks:
    host: bookmarks.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # uploads
```

```bash
helm install home oci://ghcr.io/quenchworks/charts/bookmark-stack -n bookmarks --create-namespace -f values.yaml
kubectl get secret -n bookmarks bookmark-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://bookmarks.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**Sign in before you add people:** the first person who signs in is the admin of Karakeep.

**Karakeep must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Karakeep the certificate of your authority before the install:

```bash
kubectl create namespace bookmarks
kubectl create secret generic bookmark-stack-ca -n bookmarks --from-file=ca.crt
```

If you add it later, restart Karakeep. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`bookmark-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `bookmarks`: `https://login.example.com/admin/master/console/#/bookmarks/users`. Each needs an e-mail
address. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n bookmarks home-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Karakeep makes the account at the first sign-in. Make somebody else an admin in Karakeep itself, in the list of users.

**Somebody who leaves:** switch the account off in Keycloak, then delete the person in Karakeep, in the list of users. Without the second
step an open session goes on, for up to 30 days after it was last used, and so do API keys. **Deleting the person deletes the bookmarks too.**

## Apps and the browser extension

They sign in with an API key here, because there are no passwords. Make one in the settings of Karakeep.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.bookmarks.host` | `""` | The address of Karakeep. Required |
| `global.bookmarks.signInHost` | `""` | The address of Keycloak. Required |
| `global.bookmarks.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `karakeep.settings.*` | | More [settings of Karakeep](https://docs.karakeep.app/configuration/environment-variables/), for example `OLLAMA_BASE_URL` for tags by AI |
| `karakeep.*` | | Values of the [Karakeep chart](https://quench-works.com/charts/karakeep/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `karakeep`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n bookmarks deployment/home-keycloak`.

## Back up

The bookmarks are in the volume of Karakeep, and the people in the database `bookmark-stack-keycloak-db`. Back up both together. The search
index can be made again in Karakeep's admin settings. Keep the Secrets of the namespace too: Keycloak knows the client secret in
`bookmark-stack`, and a new one would lock everybody out.
