# Quenchworks Garage Stack

[LubeLogger](https://lubelogger.com) with single sign-on, connected after one install: a log for the service, repairs, fuel, costs and
reminders of your vehicles. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  garage:
    host: garage.example.com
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
helm install garage oci://ghcr.io/quenchworks/charts/garage-stack -n garage --create-namespace -f values.yaml
kubectl get secret -n garage garage-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://garage.example.com`, press the button for **Keycloak**, and sign in with your
address and that password. Keycloak asks for a new one right away. You are the admin of LubeLogger.

Without cert-manager, leave out the annotation and put your certificate into the Secret `lubelogger-tls` (`ingress.tlsSecretName`).
A private certificate authority needs no more settings: LubeLogger asks Keycloak inside the cluster.

## Add people

Add people in Keycloak, in the realm `garage`: `https://login.example.com/admin/master/console/#/garage/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n garage garage-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

At the first sign-in, a new person chooses a name in LubeLogger. Everybody sees their own vehicles only. To share one, add the other person
to the vehicle in LubeLogger.

**Only you can change e-mail addresses.** LubeLogger knows people by their address and nothing else, also the admin. So in this realm people
cannot change their own address in Keycloak. Do not give the address of somebody who left to another person: they would get the old account.

**Somebody who leaves:** switch the account off in Keycloak, and then delete the person in LubeLogger, on the admin page. The first stops the
next sign-in. An open session does not ask Keycloak again and lasts up to a day, but it ends at once when the person is deleted.

## When Keycloak does not answer

LubeLogger starts without Keycloak, and open sessions go on. The admin can sign in with the name `admin` and this password:

```bash
kubectl get secret -n garage garage-lubelogger -o jsonpath='{.data.password}' | base64 -d
```

This password works beside Keycloak.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.garage.host` | `""` | The address of LubeLogger. Required |
| `global.garage.signInHost` | `""` | The address of Keycloak. Required |
| `global.garage.email` | `""` | The first person, who is the admin of LubeLogger. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `lubelogger.*` | | Values of the [LubeLogger chart](https://quench-works.com/charts/lubelogger/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `lubelogger`: Keycloak reads the realm of this
chart at the first start only, so that it never overwrites your people. Then restart Keycloak:
`kubectl rollout restart -n garage deployment/garage-keycloak`.

## Back up

The volume of LubeLogger holds its database, documents and settings, and `garage-stack-keycloak-db` holds the accounts. Back up the Secrets
of the namespace too.
