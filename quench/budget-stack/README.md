# Quenchworks Budget Stack

[Actual Budget](https://actualbudget.org) with single sign-on, connected after one install: envelopes, accounts, schedules and reports for a
household, on every device. People sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Keycloak has its
own PostgreSQL. Actual keeps its accounts and the budget files on its volume.

Actual takes no passwords here. The first person who signs in is its admin, so sign in yourself before you add people.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  budget:
    host: budget.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 50m      # budget files
```

```bash
helm install home oci://ghcr.io/quenchworks/charts/budget-stack -n budget --create-namespace -f values.yaml
kubectl get secret -n budget budget-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://budget.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**Actual restarts a few times at the first install.** It sets up the sign-in only at its start, so the chart starts it again until Keycloak
answers. Until then it gets no traffic: without a sign-in, the first visitor could choose a server password.

**Actual must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Actual the certificate of your authority before the install:

```bash
kubectl create namespace budget
kubectl create secret generic budget-stack-ca -n budget --from-file=ca.crt
```

If you add it later, restart Actual. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`budget-tls` (`ingress.tlsSecretName`).

## Add people

Add people in Keycloak, in the realm `budget`: `https://login.example.com/admin/master/console/#/budget/users`. Actual knows a person by
the **username**, so do not rename people later, and do not give an old username to somebody else. The admin of Keycloak is `admin`, with
this password:

```bash
kubectl get secret -n budget home-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

Actual makes the account at the first sign-in. Share a budget with somebody after that: open the budget and choose **User Access Management** in the server menu.

**The admin sees every budget,** also those that nobody shared. For a budget that only its owner can read, switch on end-to-end encryption
in the settings of the budget.

**Somebody who leaves:** switch the account off in Keycloak, and delete the person in Actual's **User Directory**. The budgets of that
person become yours. Without the second step an open session still reads and changes the shared budgets until it ends. A sign-in lasts a
week (`actual.settings.ACTUAL_TOKEN_EXPIRATION`, in seconds).

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.budget.host` | `""` | The address of Actual. Required |
| `global.budget.signInHost` | `""` | The address of Keycloak. Required |
| `global.budget.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `actual.settings.*` | | More [settings of Actual](https://actualbudget.org/docs/config/) |
| `actual.*` | | Values of the [Actual chart](https://quench-works.com/charts/actual/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `actual`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n budget deployment/home-keycloak`.

## Back up

The budgets and the people of Actual are in the volume of Actual, and the accounts in the database `budget-stack-keycloak-db`. Back up both
together. Keep the Secrets of the namespace too: Keycloak knows the client secret in `budget-stack`, and a new one would lock everybody
out.
