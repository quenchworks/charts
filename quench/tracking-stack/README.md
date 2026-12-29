# Quenchworks Tracking Stack

[Traccar](https://www.traccar.org) with single sign-on, connected after one install: see vehicles, phones and other GPS trackers on a live
map, with trips, reports, zones and alerts. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along.
Traccar and Keycloak each have their own PostgreSQL.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  tracking:
    host: tracking.example.com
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
helm install fleet oci://ghcr.io/quenchworks/charts/tracking-stack -n tracking --create-namespace -f values.yaml
kubectl get secret -n tracking tracking-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://tracking.example.com`, press **Log in with OpenID**, and sign in with your address
and that password. Keycloak asks for a new one right away. You are the admin of Traccar.

Without cert-manager, leave out its annotation and put your certificate into the Secret `tracking-tls` (`ingress.tlsSecretName`).

## Add trackers

Add a device in Traccar first, with its identifier. Traccar takes no position from a device that it does not know.

**Phones** with the Traccar Client app: set the server address to `https://tracking.example.com/trackers`. The position goes over https,
through the same Ingress. Whoever knows the identifier of a device can send positions for it, so do not choose an easy one.

**GPS trackers in vehicles** speak their own protocols over their own ports, which an Ingress does not carry. List the
[ports of your models](https://www.traccar.org/devices/) and give Traccar an address outside the cluster. Keep `osmand` in the list,
the phones need it:

```yaml
traccar:
  devicePorts:
    - { name: osmand, port: 5055 }
    - { name: teltonika, port: 5027 }
  service:
    type: LoadBalancer
```

A load balancer also opens port 8082, which is Traccar without https. Close that port in your firewall.

## Add people

Add people in Keycloak, in the realm `tracking`: `https://login.example.com/admin/master/console/#/tracking/users`. Turn on **Email
verified**, Traccar refuses other accounts. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n tracking fleet-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Traccar makes the account at the first sign-in, and knows people by their e-mail address. A new person sees no device until you share one:
in Traccar, open **Settings**, **Users**, the person, **Connections**.

**Somebody who leaves:** switch the account off in Keycloak, and delete the person in Traccar. Without the second step an access token of
that person goes on working, and so does an open session.

## When Keycloak does not answer

Your account also has a password in Traccar itself, which works without Keycloak:

```bash
kubectl get secret -n tracking fleet-traccar -o jsonpath='{.data.admin-password}' | base64 -d
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.tracking.host` | `""` | The address of Traccar. Required |
| `global.tracking.signInHost` | `""` | The address of Keycloak. Required |
| `global.tracking.email` | `""` | The first person, who is the admin of Traccar. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `ingress.trackerPath` | `/trackers` | Where phones send their position. Empty: closed |
| `traccar.env.*` | | More [settings of Traccar](https://www.traccar.org/configuration-file/), as environment variables |
| `traccar.devicePorts` | `osmand` | The ports of your trackers |
| `traccar.*` | | Values of the [Traccar chart](https://quench-works.com/charts/traccar/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `traccar`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n tracking deployment/fleet-keycloak`.

## Back up

Two databases belong together: `fleet-postgresql` with the devices and positions, and `tracking-stack-keycloak-db` with the accounts.
Add the volume `fleet-traccar` if your trackers send photos. Keep the Secrets of the namespace too: Keycloak knows the client secret in
`tracking-stack`.
