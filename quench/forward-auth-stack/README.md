# Quenchworks forward-auth-stack

One sign-in in front of apps that have no login of their own, with an optional second factor. Each part runs on a CVE-gated
image:

| Component | What it does |
|---|---|
| [Traefik](https://github.com/traefik/traefik) | the ingress controller. For a protected app, it asks Authelia about every request |
| [Authelia](https://github.com/authelia/authelia) | the sign-in page, passwords, codes and sessions |

Need users who register themselves, or apps that sign in through OpenID Connect? Take
[identity-stack](https://quench-works.com/charts/identity-stack/) with Keycloak instead.

## Install

1. Make a password hash. The command asks for the password:

```sh
kubectl run hash -it --rm --restart=Never --image=ghcr.io/quenchworks/images/authelia:4.39.28 \
  --command -- authelia crypto hash generate argon2
```

2. Write the users to `users.yml`. There is no default user:

```yaml
users:
  mona:
    displayname: Mona
    email: mona@example.com
    password: "$argon2id$v=19$..."
    groups: [family]
```

3. Create the Secret, then install:

```sh
kubectl create namespace auth
kubectl -n auth create secret generic forward-auth-users --from-file=users.yml
helm install sso oci://ghcr.io/quenchworks/charts/forward-auth-stack -n auth \
  --set global.auth.domain=home.example.com --set traefik.service.type=LoadBalancer
```

4. In your DNS, point `auth.home.example.com` and the names of your apps at the address of the service `sso-traefik`.

## Protect an app

Add the annotation to its Ingress. `auth` in it is the namespace of this stack:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-app
  annotations:
    traefik.ingress.kubernetes.io/router.entrypoints: websecure
    traefik.ingress.kubernetes.io/router.tls: "true"
    traefik.ingress.kubernetes.io/router.middlewares: auth-forward-auth@kubernetescrd
spec:
  ingressClassName: traefik
  rules:
    - host: my-app.home.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend: { service: { name: my-app, port: { number: 80 } } }
```

The app gets the name of the user in the header `Remote-User`, and also `Remote-Groups`, `Remote-Email` and `Remote-Name`.

## Before you rely on it

- **An app without the annotation is open to everyone.**
- **Close the way around it.** Anything that reaches the service of your app directly skips the sign-in, and can send its own
  `Remote-User`. Allow only the Traefik pods in the app's NetworkPolicy.
- **Everyone in `users.yml` may open every protected app.** For rules by group or app, set
  `authelia.configuration.access_control.rules`.
- **Bring a certificate.** Without `global.auth.tlsSecret`, browsers warn about Traefik's own one.
- **When Authelia is down, protected apps are closed**, not open. A request then waits 30 seconds before it fails.

## Second factor

With `global.auth.policy: two_factor`, a password alone no longer opens an app. Give each user a code generator. The
command prints a link that starts with `otpauth://`, which authenticator apps read, so treat it like a password:

```sh
kubectl -n auth exec deploy/sso-authelia -- \
  authelia storage user totp generate mona --config /config/configuration.yml
```

Users who add their own device get a code by mail first. That needs a mail server:

```yaml
authelia:
  configuration:
    notifier:
      filesystem: null
      smtp:
        address: submission://mail.example.com:587
        sender: Sign-in <auth@example.com>
```

## Good to know

- After a change to the Secret, run `kubectl -n auth rollout restart deployment/sso-authelia`. Sessions are in memory, so a
  restart signs everyone out. For sessions that survive, turn on `authelia.valkey.enabled`.
- Users cannot change their password on the page, because the Secret is read-only.
- Three wrong passwords within two minutes lock a user for five minutes.
- Codes and devices are in a database on a volume. Keep the Secret `sso-authelia` too: without its keys that database is
  useless.
- Install the stack once per namespace: its middleware and the Secret have fixed names.

## Values

| Value | Default | Meaning |
|---|---|---|
| `global.auth.domain` | required | the domain that your apps share. The sign-in page is at `auth.` below it |
| `global.auth.policy` | `one_factor` | `one_factor`: a password. `two_factor`: a password and a code or key |
| `global.auth.tlsSecret` | | a `kubernetes.io/tls` Secret for the sign-in page |
| `traefik.service.type` | `ClusterIP` | `LoadBalancer` to give Traefik an address of its own |
| `traefik.*`, `authelia.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, in front of go-httpbin: without a sign-in, a visitor has to be sent to the sign-in page and see nothing
of the app. A wrong password has to fail and the right one has to open the app, which has to learn the name of the user. A
`Remote-User` that the visitor sends has to be replaced. With `two_factor`, the password alone has to fail and a code has to
open the app, also after new pods. Without Authelia, the app has to stay closed. The test does not use a browser, a mail
server or a security key.
