# Quenchworks Wiki Stack

[BookStack](https://www.bookstackapp.com) with single sign-on, connected after one install: a wiki with books, chapters and
pages, and people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Groups in Keycloak
decide who is an admin, who may write and who only reads. BookStack has its own MariaDB, Keycloak its own PostgreSQL.

The password form of BookStack is off, and so is its well-known first account `admin@admin.com`.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  wiki:
    host: wiki.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # attachments and pictures
```

```bash
helm install team oci://ghcr.io/quenchworks/charts/wiki-stack -n wiki --create-namespace -f values.yaml
kubectl get secret -n wiki wiki-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://wiki.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**BookStack must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give BookStack the certificate of your authority before the install:

```bash
kubectl create namespace wiki
kubectl create secret generic wiki-stack-ca -n wiki --from-file=ca.crt
```

If you add it later, restart BookStack. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`wiki-tls` (`ingress.tlsSecretName`).

## Add people

Add them in Keycloak, in the realm `wiki`: `https://login.example.com/admin/master/console/#/wiki/users`. Each needs an e-mail
address. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n wiki team-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**The groups in Keycloak decide what somebody may do, at every sign-in:**

| Group | In BookStack |
|---|---|
| none | sees nothing |
| `viewer` | reads. Every new person joins it by itself |
| `editor` | also writes |
| `admin` | everything, including the settings. The first person is in it. Keep at least one person in it |

You can make more roles in BookStack: a group in Keycloak with the same name, in lower case and with `-` for a space, gives that
role. A role that somebody gives by hand in BookStack is gone at the next sign-in.

**Somebody who leaves:** switching the account off in Keycloak stops new sign-ins, but an open session in BookStack stays until
it has been unused for two hours. Delete the person in BookStack too, under Settings, Users. You can give their pages to
somebody else there.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.wiki.host` | `""` | The address of BookStack. Required |
| `global.wiki.signInHost` | `""` | The address of Keycloak. Required |
| `global.wiki.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `bookstack.settings` | | More [settings of BookStack](https://github.com/BookStackApp/BookStack/blob/development/.env.example.complete), for example `MAIL_*` |
| `bookstack.*` | | Values of the [BookStack chart](https://quench-works.com/charts/bookstack/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**When Keycloak is down, nobody can sign in,** because the password form is off. Whoever is signed in stays so.

**To change an address later,** change it in the values and also in Keycloak, in the client `bookstack`: Keycloak reads the realm
of this chart at the first start only, so that it never overwrites your people. The pages keep links to the old address until you
run `php artisan bookstack:update-url` in the BookStack pod.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n wiki deployment/team-keycloak`.

## Back up

The pages are in the database `team-mariadb`, the pictures and attachments in the volume `team-bookstack`, and the people in the
database `wiki-stack-keycloak-db`. Back up all three together. Keep the Secrets of the namespace too: Keycloak knows the client
secret in `wiki-stack`, and a new one would lock everybody out.
