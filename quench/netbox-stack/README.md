# Quenchworks NetBox Stack

[NetBox](https://netboxlabs.com/oss/netbox/) with single sign-on, connected after one install: your networks and addresses, sites, racks,
devices, cables and virtual machines in one place, with a REST and a GraphQL API for your tools. People sign in with the accounts of a
[Keycloak](https://www.keycloak.org) that comes along. NetBox and Keycloak each have their own PostgreSQL.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  netbox:
    host: netbox.example.com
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
helm install inventory oci://ghcr.io/quenchworks/charts/netbox-stack -n netbox --create-namespace -f values.yaml
kubectl get secret -n netbox netbox-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://netbox.example.com`, press **Keycloak**, and sign in with your address and that
password. Keycloak asks for a new one right away. You are a superuser of NetBox.

Without cert-manager, leave out its annotation and put your certificate into the Secret `netbox-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `netbox`: `https://login.example.com/admin/master/console/#/netbox/users`. The admin of Keycloak is
`admin`, with this password:

```bash
kubectl get secret -n netbox inventory-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

NetBox makes the account at the first sign-in. A new person may read nothing until you say so: in NetBox under **Admin**, make a group, a
permission for that group with the kinds of objects and the actions (**view** to read), and put the person into the group.

**Somebody who leaves:** switch the account off in Keycloak, and take the mark **Active** away from the person in NetBox. Without the
second step an API token of that person goes on working, and so does an open session.

**On a shared computer,** signing out of NetBox leaves you signed in to Keycloak. Close the browser too.

## When Keycloak does not answer

NetBox starts without Keycloak, and has an account `admin` of its own. No account from Keycloak can take it over: somebody called `admin`
there gets another name in NetBox. Its password:

```bash
kubectl get secret -n netbox inventory-netbox -o jsonpath='{.data.admin-password}' | base64 -d
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.netbox.host` | `""` | The address of NetBox. Required |
| `global.netbox.signInHost` | `""` | The address of Keycloak. Required |
| `global.netbox.email` | `""` | The first person, who is a superuser of NetBox. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `netbox.extraConfig` | the sign-in | [Settings of NetBox](https://netboxlabs.com/docs/netbox/configuration/) in Python. To add yours, copy the default first |
| `netbox.*` | | Values of the [NetBox chart](https://quench-works.com/charts/netbox/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `netbox`: Keycloak reads the realm of this
chart at the first start only, so that it never overwrites your people. Then restart both:
`kubectl rollout restart -n netbox deployment/inventory-netbox deployment/inventory-keycloak`.

## Back up

Two databases belong together: `inventory-postgresql` with the inventory, and `netbox-stack-keycloak-db` with the accounts. The volume of
`inventory-netbox` holds uploaded pictures and scripts. Keep the Secrets of the namespace too: without `inventory-netbox` every API token
stops working.
