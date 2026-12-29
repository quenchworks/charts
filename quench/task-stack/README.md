# Quenchworks Task Stack

[Vikunja](https://vikunja.io) with single sign-on, connected after one install: to-do lists, boards and calendars for a team, and
people sign in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. Every group in Keycloak is a team in
Vikunja, so you share a project with a group. Keycloak has its own PostgreSQL. Vikunja keeps its data in a file on its volume.

Vikunja has no accounts and no password form of its own here: nobody can sign up.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  tasks:
    host: tasks.example.com
    signInHost: login.example.com
    email: you@example.com
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: 20m      # attachments
```

```bash
helm install team oci://ghcr.io/quenchworks/charts/task-stack -n tasks --create-namespace -f values.yaml
kubectl get secret -n tasks task-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://tasks.example.com` and sign in with your address and that password.
Keycloak asks for a new one right away.

**No button to sign in?** Vikunja shows it after it has reached Keycloak. It tries at its start and then about every minute, and less
often if Keycloak stays away. Wait a moment and load the page again.

**Vikunja must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Vikunja the certificate of your authority before the install:

```bash
kubectl create namespace tasks
kubectl create secret generic task-stack-ca -n tasks --from-file=ca.crt
```

If you add it later, restart Vikunja. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`task-tls` (`ingress.tlsSecretName`).

## Add people and teams

Add people in Keycloak, in the realm `tasks`: `https://login.example.com/admin/master/console/#/tasks/users`. Each needs an e-mail
address. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n tasks team-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**Groups in Keycloak are teams in Vikunja.** Everybody new is in the group `everyone`. Make a group for every part of your team that
shares projects. In Vikunja, share a project with the team of that name, for example `everyone (Keycloak)`, and choose whether it may read, write or
administer.

Vikunja updates the teams of a person **at every sign-in**. Somebody who joins a group sees its projects after signing in again, and
somebody who leaves it loses them then.

**Somebody who leaves:** switch the account off in Keycloak, and in Vikunja too. That ends an open session, which otherwise goes on:

```bash
kubectl exec -n tasks team-vikunja-0 -- vikunja user list
kubectl exec -n tasks team-vikunja-0 -- vikunja user change-status <id> --disable
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.tasks.host` | `""` | The address of Vikunja. Required |
| `global.tasks.signInHost` | `""` | The address of Keycloak. Required |
| `global.tasks.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `vikunja.extraEnvVars` | `[]` | More [settings of Vikunja](https://vikunja.io/docs/config-options/), for example `VIKUNJA_MAILER_*` for reminders by mail |
| `vikunja.*` | | Values of the [Vikunja chart](https://quench-works.com/charts/vikunja/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**When Keycloak is down, nobody can sign in,** because Vikunja has no password form here.

**To change an address later,** change it in the values and also in Keycloak, in the client `vikunja`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n tasks deployment/team-keycloak`.

## Back up

The tasks and attachments are in the volume `data-team-vikunja-0`, and the people in the database `task-stack-keycloak-db`. Back up
both together. Keep the Secrets of the namespace too: Keycloak knows the client secret in `task-stack`, and a new one would lock
everybody out.
