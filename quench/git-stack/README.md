# Quenchworks Git Stack

[Gitea](https://about.gitea.com) with single sign-on, connected after one install: code, reviews, issues and packages, and your
team signs in with the accounts of a [Keycloak](https://www.keycloak.org) that comes along. A group in Keycloak decides who is an
admin, and groups can fill the teams in Gitea. Each of the two has its own PostgreSQL.

Gitea has no password form here, and git and the API take no passwords. People make tokens for these.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  git:
    host: git.example.com
    signInHost: login.example.com
    email: you@example.com
    username: you              # also your name in Gitea. "admin" is not possible there
    firstname: Your
    lastname: Name
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
    nginx.ingress.kubernetes.io/proxy-body-size: "0"      # large pushes and packages
```

```bash
helm install team oci://ghcr.io/quenchworks/charts/git-stack -n git --create-namespace -f values.yaml
kubectl get secret -n git git-stack -o jsonpath='{.data.first-password}' | base64 -d
```

Gitea waits for Keycloak at the first start and restarts a few times until it answers. Then open `https://git.example.com` and
sign in with your user name and that password. Keycloak asks for a new one right away.

**Gitea must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Gitea the certificate of your authority before the install:

```bash
kubectl create namespace git
kubectl create secret generic git-stack-ca -n git --from-file=ca.crt
```

If you add it later, restart Gitea. Leave out the annotation of cert-manager and put the certificate itself into the Secret
`git-tls` (`ingress.tlsSecretName`).

## Add people

Add them in Keycloak, in the realm `git`: `https://login.example.com/admin/master/console/#/git/users`. Each needs a user name,
which becomes the name in Gitea, and an e-mail address. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n git team-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**The group `admin` makes somebody an admin of Gitea.** The first person is in it. Keep at least one person in it.

**A group can fill a team.** Make the organization and the team in Gitea, make the group in Keycloak, and connect them:

```yaml
gitea:
  oauth:
    groupTeamMap:
      developers:                  # the group in Keycloak
        my-org: [Developers]       # the organization and its teams in Gitea
    groupTeamMapRemoval: true      # who leaves the group leaves the team
```

Groups count at every sign-in, not in between.

## Git and the API

Everybody makes a token in Gitea, under Settings, Applications, and uses it in place of the password:

```bash
git clone https://git.example.com/my-org/code.git
```

An Ingress carries no SSH. For `git@...` addresses, publish port 2222 of the Service `team-gitea` yourself.

## Somebody who leaves

Switching the account off in Keycloak stops new sign-ins, but **an open session, tokens and SSH keys go on in Gitea.** Block the
account there too: Site Administration, Identity & Access, User Accounts, edit the person and tick "Disable Sign-In".

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.git.host` | `""` | The address of Gitea. Required |
| `global.git.signInHost` | `""` | The address of Keycloak. Required |
| `global.git.email` | `""` | The first person. Required |
| `global.git.username` | part before the @ | User name of the first person |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `gitea.oauth.groupTeamMap` | `{}` | Groups that fill teams |
| `gitea.*` | | Values of the [Gitea chart](https://quench-works.com/charts/gitea/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**When Keycloak is down, nobody can sign in,** but git with a token goes on, and Gitea starts without it.

**To change an address later,** change it in the values and also in Keycloak, in the client `gitea`: Keycloak reads the realm of
this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n git deployment/team-keycloak`.

## Back up

The code is in the volume of `team-gitea-0`, issues and reviews in the database `team-postgresql`, and the people in the database
`git-stack-keycloak-db`. Back up all three together. Keep the Secrets of the namespace too: Keycloak knows the client secret in
`git-stack`, and `team-gitea` has the key that Gitea encrypts with.
