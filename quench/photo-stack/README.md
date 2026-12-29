# Quenchworks Photo Stack

[Immich](https://immich.app) with single sign-on, connected after one install: your photos and videos, backed up from every
phone, and people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Each has its own
PostgreSQL, and Immich has its Valkey and its machine learning, which finds people and things in the pictures. It downloads its
models from Hugging Face when it first needs them.

Without this chart, somebody has to make a client in Keycloak, copy its secret into the settings of Immich, and make Keycloak
send who is an admin. And a new Immich lets whoever opens it first create the admin account. Here nobody can: the first
person of this chart is the admin.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  photos:
    host: photos.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: "0"      # no limit: videos are large
    nginx.ingress.kubernetes.io/proxy-read-timeout: "600"
immich:
  persistence:
    size: 500Gi                                          # room for all photos and videos
```

```bash
helm install family oci://ghcr.io/quenchworks/charts/photo-stack -n photos --create-namespace -f values.yaml
kubectl get secret -n photos photo-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://photos.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**On the phone,** install the Immich app, enter `https://photos.example.com` and sign in with the same account. The phone must
trust your certificate.

Without cert-manager, put your certificate into the Secret `photos-tls` (`ingress.tlsSecretName`). It can be from your own
certificate authority: Immich talks to Keycloak inside the cluster and does not check it.

## Add people

Add them in Keycloak, in the realm `photos`: `https://login.example.com/admin/master/console/#/photos/users`. The admin of
Keycloak is `admin`, with this password:

```bash
kubectl get secret -n photos family-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Everybody sees only their own photos and what others share with them.

**The groups in Keycloak decide who is an admin of Immich, at every sign-in:**

- `admin`: admins. The first person is in it. Keep at least one person in it.
- `everyone`: every new person joins it by itself. **Leave people in it:** for somebody in no group at all, Immich keeps what
  they were before, so a former admin would stay one.

**Somebody who leaves:** switching the account off in Keycloak stops new sign-ins, but a phone or browser that is signed in
stays so. Delete the person in Immich too, under Administration, Users.

## Settings

The sign-in settings come from this chart, and Immich shows them as locked. Change everything else in Immich as usual, under
Administration, Settings.

| Key | Default | What it does |
|---|---|---|
| `global.photos.host` | `""` | The address of Immich. Required |
| `global.photos.signInHost` | `""` | The address of Keycloak. Required |
| `global.photos.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `immich.*` | | Values of the [Immich chart](https://quench-works.com/charts/immich/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**When Keycloak is down, nobody can sign in,** because the password form is off. Whoever is signed in stays so.

**To change an address later,** change it in the values and also in Keycloak, in the client `immich`: Keycloak reads the realm
of this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n photos deployment/family-keycloak`.

## Back up

The photos are in the volume `family-immich`, what Immich knows about them in the database `family-postgresql`, and the people
in `photo-stack-keycloak-db`. Back up all three together. Keep the Secrets of the namespace too: Keycloak knows the client
secret in `photo-stack`, and a new one would lock everybody out.
