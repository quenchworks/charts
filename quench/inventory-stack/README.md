# Quenchworks Inventory Stack

[Homebox](https://homebox.software) with single sign-on, connected after one install: the things a household or a team owns, with places,
labels, warranties and receipts, and people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Keycloak
has its own PostgreSQL. Homebox keeps its database and its files on its volume.

Homebox takes no passwords here, and its page goes straight to Keycloak. Everybody starts with a collection of their own and can invite
others to it.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  inventory:
    host: inventory.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # photos and receipts
```

```bash
helm install home oci://ghcr.io/quenchworks/charts/inventory-stack -n inventory --create-namespace -f values.yaml
kubectl get secret -n inventory inventory-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://inventory.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**Homebox restarts a few times at the first install.** It looks for Keycloak only once, at its start, so the chart starts it again until the
sign-in works. If Homebox restarts later while Keycloak is down, it waits in the same way.

**Homebox must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Homebox the certificate of your authority before the install:

```bash
kubectl create namespace inventory
kubectl create secret generic inventory-stack-ca -n inventory --from-file=ca.crt
```

If you add it later, restart Homebox. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`inventory-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `inventory`: `https://login.example.com/admin/master/console/#/inventory/users`. Each needs an e-mail
address, with **Email verified** switched on. Homebox refuses everybody else, because it also finds an account by its address. The admin of
Keycloak is `admin`, with this password:

```bash
kubectl get secret -n inventory home-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Homebox makes the account at the first sign-in, with an empty collection. To share yours, make an invitation on
the page **Invites** of the collection. The other person signs in first, chooses **Join Existing Collection** and enters the code.

**Somebody who leaves:** switch the account off in Keycloak, and remove the person on the page **Members** of every shared collection in Homebox.
Without the second step an open session still reads and changes them. Homebox has no admin who could end the sessions of other people.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.inventory.host` | `""` | The address of Homebox. Required |
| `global.inventory.signInHost` | `""` | The address of Keycloak. Required |
| `global.inventory.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `homebox.settings.*` | | More [settings of Homebox](https://homebox.software/en/quick-start/configure/) |
| `homebox.*` | | Values of the [Homebox chart](https://quench-works.com/charts/homebox/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `homebox`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n inventory deployment/home-keycloak`.

## Back up

The items, photos and receipts are in the volume of Homebox, and the people in the database `inventory-stack-keycloak-db`. Back up both
together. Keep the Secrets of the namespace too: Keycloak knows the client secret in `inventory-stack`, and a new one would lock everybody out.
