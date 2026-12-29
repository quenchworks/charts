# Quenchworks Remote Desktop Stack

[Guacamole](https://guacamole.apache.org) with single sign-on, connected after one install: Windows and Linux desktops (RDP and VNC) and
terminals (SSH and telnet) in the browser, with nothing to install on the computer in front of you. People sign in with the accounts of a
[Keycloak](https://www.keycloak.org) that comes along. Guacamole and Keycloak each have their own PostgreSQL.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  desktop:
    host: desk.example.com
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
helm install desk oci://ghcr.io/quenchworks/charts/remote-desktop-stack -n desktop --create-namespace -f values.yaml
kubectl get secret -n desktop remote-desktop-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://desk.example.com`, follow the link to **OpenID** below the form, and sign in with
your address and that password. Keycloak asks for a new one right away. You are the admin of Guacamole: add machines under **Settings**,
**Connections**.

Without cert-manager, leave out its annotation and put your certificate into the Secret `guacamole-tls` (`ingress.tlsSecretName`).

The machines must be reachable from the cluster: the Pod `desk-guacamole-guacd` opens the connections.

## Add people

Add people in Keycloak, in the realm `desktop`: `https://login.example.com/admin/master/console/#/desktop/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n desktop desk-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Guacamole makes the account at the first sign-in. A new person sees no machine until you say so, and groups are the shortest way:

1. In Keycloak, make a group such as `Servers` and put people into it.
2. In Guacamole, under **Settings**, **Groups**, make a group with the same name and mark its connections.

**Guacamole knows people by their username in Keycloak.** A new person with the username of somebody who left gets the rights of that
account, so delete the account in Guacamole too.

**Somebody who leaves:** switch the account off in Keycloak, and mark **Login disabled** for the person in Guacamole. Both stop the next
sign-in, not a session that is open: it goes on until the person has been away for an hour. To end it at once, restart Guacamole, which
signs everybody out: `kubectl rollout restart -n desktop deployment/desk-guacamole`.

**On a shared computer,** signing out of Guacamole leaves you signed in to Keycloak. Close the browser too.

## When Keycloak does not answer

Guacamole starts without Keycloak. The first person can then sign in with the form, with their address and this password:

```bash
kubectl get secret -n desktop guacamole-db -o jsonpath='{.data.admin-password}' | base64 -d
```

This password belongs to the admin account of Guacamole and works beside Keycloak. When the first person leaves, make another admin first,
then disable that account as above.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.desktop.host` | `""` | The address of Guacamole. Required |
| `global.desktop.signInHost` | `""` | The address of Keycloak. Required |
| `global.desktop.email` | `""` | The first person, who is the admin of Guacamole. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `guacamole.extraEnvVars` | the sign-in | [Properties of Guacamole](https://guacamole.apache.org/doc/gug/configuring-guacamole.html) as environment variables. To add yours, copy the default first. `EXTENSION_PRIORITY: openid` goes to Keycloak at once, without the form |
| `guacamole.*` | | Values of the [Guacamole chart](https://quench-works.com/charts/guacamole/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**Keep one replica of Guacamole.** It holds the open sessions in memory, so a restart signs everybody out.

**To change an address later,** change it in the values and also in Keycloak, in the client `guacamole`: Keycloak reads the realm of this
chart at the first start only, so that it never overwrites your people. Then restart Keycloak:
`kubectl rollout restart -n desktop deployment/desk-keycloak`.

## Back up

Two databases belong together: `guacamole-postgresql` with the machines, their passwords and the rights, and
`remote-desktop-stack-keycloak-db` with the accounts. Guacamole keeps the passwords of machines unencrypted in its database, so guard its
backups. Keep the Secrets of the namespace too.
