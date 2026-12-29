# Quenchworks Password Stack

[Vaultwarden](https://github.com/dani-garcia/vaultwarden) with single sign-on, connected after one install: a server for the
[Bitwarden](https://bitwarden.com/download/) apps and browser extensions, and people sign in with the accounts of a
[Keycloak](https://www.keycloak.org) that comes along, with its own PostgreSQL.

Nobody without an account in Keycloak gets a vault. Vaultwarden is an unofficial server: please do not ask Bitwarden for help
with it.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With ingress-nginx and cert-manager:

```yaml
# values.yaml
global:
  passwords:
    host: vault.example.com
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
helm install vault oci://ghcr.io/quenchworks/charts/password-stack -n passwords --create-namespace -f values.yaml
kubectl get secret -n passwords password-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://vault.example.com`, enter your address and choose single sign-on:

1. **Keycloak** asks for the password above, and for a new one right away. It proves who you are.
2. **Vaultwarden** asks you to choose a master password, on a page called "Join organization". It encrypts your vault on your
   own device.

**Nobody can reset a master password,** not even the admin. Whoever forgets it loses the vault. Take one that differs from the
password in Keycloak: then the admin of Keycloak, who can set that one, still cannot read a vault.

**Vaultwarden must reach the sign-in address from inside the cluster,** by its public name.

## Your own certificate authority

If a public authority did not sign the certificate, give Vaultwarden the certificate of your authority before the install:

```bash
kubectl create namespace passwords
kubectl create secret generic password-stack-ca -n passwords --from-file=ca.crt
```

If you add it later, restart Vaultwarden. Leave out the annotation of cert-manager and put the certificate itself into the
Secret `passwords-tls` (`ingress.tlsSecretName`).

## Add people

Add them in Keycloak, in the realm `passwords`: `https://login.example.com/admin/master/console/#/passwords/users`. **Switch on
"Email verified",** or Vaultwarden refuses them. The admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n passwords vault-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

To share passwords, make an organization in Vaultwarden and invite people there.

**Somebody who leaves:** switch the account off in Keycloak. New sign-ins stop at once, and an open session ends when it next
renews itself, after 10 minutes at most. What the person has already seen or copied is still known to them: change the shared
passwords.

## Settings

| Key | Default | What it does |
|---|---|---|
| `global.passwords.host` | `""` | The address of Vaultwarden. Required |
| `global.passwords.signInHost` | `""` | The address of Keycloak. Required |
| `global.passwords.email` | `""` | The first person. Required |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `vaultwarden.settings` | sign-ups off | More [settings of Vaultwarden](https://github.com/dani-garcia/vaultwarden/blob/main/.env.template) |
| `vaultwarden.*` | | Values of the [Vaultwarden chart](https://quench-works.com/charts/vaultwarden/) |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

People stay signed in for 7 days without use and for 30 days at most. Change it in Keycloak, in the realm settings, under
Sessions.

Install the stack once per namespace: the objects that its parts share have fixed names.

**When Keycloak is down, nobody can sign in,** and open sessions cannot renew. The apps still open the copy of the vault that
they keep.

**To change an address later,** change it in the values and also in Keycloak, in the client `vaultwarden`: Keycloak reads the
realm of this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n passwords deployment/vault-keycloak`.

## Back up

The vaults and the keys of the server are in the volume `vault-vaultwarden`, and the people in the database
`password-stack-keycloak-db`. Back up both together. Keep the Secrets of the namespace too: Keycloak knows the client secret in
`password-stack`, and a new one would lock everybody out.
