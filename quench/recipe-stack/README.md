# Quenchworks Recipe Stack

[Mealie](https://mealie.io) with single sign-on, connected after one install: recipes, meal plans and shopping lists, and people sign
in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. A group in Keycloak decides who is an admin.
Keycloak has its own PostgreSQL. Mealie keeps its data in SQLite on its volume.

Nobody can sign up in Mealie, and its page goes straight to Keycloak.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  recipes:
    host: recipes.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # photos and backups
```

```bash
helm install home oci://ghcr.io/quenchworks/charts/recipe-stack -n recipes --create-namespace -f values.yaml
kubectl get secret -n recipes recipe-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://recipes.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away. You are an admin of Mealie.

**Mealie must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Mealie the certificate of your authority before the install:

```bash
kubectl create namespace recipes
kubectl create secret generic recipe-stack-ca -n recipes --from-file=ca.crt
```

Then set `global.recipes.ownCA: true`. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`recipe-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `recipes`: `https://login.example.com/admin/master/console/#/recipes/users`. Each needs a first or
last name and an e-mail address with **Email verified** switched on, otherwise Mealie refuses the sign-in. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n recipes home-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Mealie makes the account at the first sign-in. Everybody new joins the same household and sees its recipes. An admin can move people
to other households in Mealie.

**The group `admin` in Keycloak makes somebody an admin of Mealie.** Mealie checks it at every sign-in: somebody who joins or leaves the
group has to sign in again before it counts.

**Somebody who leaves:** switch the account off in Keycloak, then delete the person in Mealie, under the admin settings. Without the second
step an open session goes on.

## The admin that Mealie brings along

Mealie always makes a first admin of its own, `changeme@example.com`. Its password is generated, and it still works at Mealie's API
and at `https://recipes.example.com/login?direct=1` if you set `mealie.settings.ALLOW_PASSWORD_LOGIN` to `"true"`. Keep it for the day when
Keycloak does not work, or delete that person in Mealie:

```bash
kubectl get secret -n recipes home-mealie -o jsonpath='{.data.admin-password}' | base64 -d
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.recipes.host` | `""` | The address of Mealie. Required |
| `global.recipes.signInHost` | `""` | The address of Keycloak. Required |
| `global.recipes.email` | `""` | The first person. Required |
| `global.recipes.ownCA` | `false` | Trust the certificate in the Secret `recipe-stack-ca` |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `mealie.settings.*` | | More [settings of Mealie](https://docs.mealie.io/documentation/getting-started/installation/backend-config/) |
| `mealie.*` | | Values of the [Mealie chart](https://quench-works.com/charts/mealie/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `mealie`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n recipes deployment/home-keycloak`.

## Back up

The recipes and photos are in the volume of Mealie, and the people in the database `recipe-stack-keycloak-db`. Back up both together.
Keep the Secrets of the namespace too: Keycloak knows the client secret in `recipe-stack`, and a new one would lock everybody out.
