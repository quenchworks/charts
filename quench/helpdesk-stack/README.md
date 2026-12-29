# Quenchworks Help Desk Stack

A help desk with single sign-on, connected after one install: [Zammad](https://zammad.org) for the tickets and
[Keycloak](https://www.keycloak.org) for the sign-in. Each has its own PostgreSQL, and Zammad has its Valkey.

Without this chart, somebody has to make a client in Keycloak, copy its settings into Zammad, and turn the sign-in on by
hand. And until the setup wizard is done, the first visitor of Zammad can make themselves the admin. Here, the first admin
exists before the page opens.

## Install

You need two addresses, an Ingress controller, and one certificate for both addresses. With cert-manager:

```yaml
# values.yaml
global:
  helpdesk:
    host: help.example.com
    signInHost: login.example.com
ingress:
  className: nginx
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt
zammad:
  admin:
    email: you@example.com
    firstname: Your
    lastname: Name
```

```bash
helm install desk oci://ghcr.io/quenchworks/charts/helpdesk-stack -n helpdesk --create-namespace -f values.yaml
kubectl get secret -n helpdesk helpdesk-stack -o jsonpath='{.data.first-password}' | base64 -d
```

The first start takes a few minutes. Then open `https://help.example.com`, choose **Keycloak**, and sign in with your
address and that password. Keycloak asks for a new one right away. You are an admin in Zammad.

Without cert-manager, put your certificate into the Secret `helpdesk-tls` (`ingress.tlsSecretName`). **https is required:**
Zammad looks for its sign-in server over https only.

## Add your team

Add people in Keycloak, in the realm `helpdesk`: `https://login.example.com/admin/master/console/#/helpdesk/users`. The
admin of Keycloak is `admin`, with this password:

```bash
kubectl get secret -n helpdesk desk-keycloak -o jsonpath='{.data.admin-password}' | base64 -d
```

**Somebody who signs in for the first time is a customer in Zammad** and sees only their own tickets. Make them an agent in
Zammad under Admin, Users.

A person whose e-mail address Zammad knows already gets that account, so whoever decides about addresses in Keycloak also
decides who can be whom in Zammad. The self-registration in Keycloak is off. If you turn it on, turn on the check of the
e-mail address too.

## E-mail

**Without a mailbox, Zammad neither receives nor sends any mail.** Tickets still work through the web page. Connect one in
Zammad under Admin, Channels, Email. Keycloak needs an SMTP server too before people can reset a forgotten password: in the
realm settings, under Email.

## Your own certificate authority

If a public authority did not sign the certificate, Zammad does not trust the sign-in address until you give it the
certificate of your authority:

```bash
kubectl create secret generic company-ca -n helpdesk --from-file=ca.crt
```

```yaml
zammad:
  caCertificates:
    existingSecret: company-ca
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `global.helpdesk.host` | `""` | The address of Zammad. Required |
| `global.helpdesk.signInHost` | `""` | The address of Keycloak. Required |
| `zammad.admin.email` | `""` | The first person. Required |
| `zammad.settings` | sign-in | More [Zammad settings](https://quench-works.com/charts/zammad/) by their name, set at every start |
| `zammad.elasticsearch.*` | off | Full-text search on an Elasticsearch or OpenSearch service that you run |
| `ingress.*` | on | Class, annotations and the TLS Secret of both addresses |
| `keycloak.*`, `keycloakdb.*` | | Values of the [Keycloak](https://quench-works.com/charts/keycloak/) and PostgreSQL charts |

Install the stack once per namespace: the objects that its parts share have fixed names.

**To change an address later,** change it in the values and also in Keycloak, in the client `zammad`: Keycloak reads the
realm of this chart at the first start only, so that it never overwrites your people.
After a new sign-in address, restart Keycloak, which does not do that by itself: `kubectl rollout restart -n helpdesk deployment/desk-keycloak`.

## Back up

Back up both databases together: `desk-postgresql` has the tickets, `helpdesk-stack-keycloak-db` the people. Keep the
Secrets of the namespace too. Zammad keeps attachments in its database, unless you change that in its settings.
