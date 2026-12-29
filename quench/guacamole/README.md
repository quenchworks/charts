# guacamole

Apache Guacamole, clientless remote desktop in the browser for RDP, VNC, SSH and
telnet hosts, in one install:
- **the web app** (Tomcat 9), which users open at `/guacamole/`;
- **guacd**, the proxy daemon that speaks each remote protocol;
- **PostgreSQL**, for users, connections and history (QuenchWorks postgresql chart).

Every image is hardened, nonroot, CVE-gated, pinned by digest and cosign-signed.

## Install

```sh
helm install guac oci://ghcr.io/quenchworks/charts/guacamole
kubectl get secret guacamole-db -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward svc/guac-guacamole 8080:8080   # http://127.0.0.1:8080/guacamole/
```

Log in as `guacadmin` with that password, then add connections under Settings.

## How the pieces connect

- **Database init.** Guacamole does not create its own tables. On first install an
  init container copies the schema SQL out of the guacamole image, and a second one
  (psql, the postgresql image) applies it once. Later upgrades see the tables and
  skip it.
- **No default password.** Upstream's schema creates `guacadmin/guacadmin`. The init
  gives that account the name `admin.username` and the password `admin.password`, or
  a generated one kept in the `guacamole-db` Secret.
- **Configuration** is environment variables: the image enables Guacamole's
  `enable-environment-properties`, so any property works as an upper-case variable
  through `extraEnvVars` (for example `LDAP_HOSTNAME` with the LDAP extension added).
  Values may hold templates.
- **guacd isolation.** guacd has no authentication and connects to any host it is
  told to, so a NetworkPolicy admits only the web app's pods.
- **Fixed names.** The PostgreSQL pieces are `guacamole-postgresql` and the
  `guacamole-db` Secret. Install one per namespace.

## Sign-in with OpenID Connect

The image carries Guacamole's own OpenID extension and loads it when `OPENID_CLIENT_ID`
is set. With Keycloak:

```yaml
admin:
  username: you              # your username at the provider: you are the admin at once
extraEnvVars:
  - { name: OPENID_CLIENT_ID, value: guacamole }
  - { name: OPENID_ISSUER, value: https://login.example.com/realms/main }
  - { name: OPENID_AUTHORIZATION_ENDPOINT, value: https://login.example.com/realms/main/protocol/openid-connect/auth }
  - { name: OPENID_JWKS_ENDPOINT, value: https://login.example.com/realms/main/protocol/openid-connect/certs }
  - { name: OPENID_REDIRECT_URI, value: https://desk.example.com/guacamole/ }
  - { name: OPENID_USERNAME_CLAIM_TYPE, value: preferred_username }
  - { name: POSTGRESQL_AUTO_CREATE_ACCOUNTS, value: "true" }
  - { name: EXTENSION_PRIORITY, value: "*, openid" }   # the password form first, with a link to the provider
```

- **The provider must allow the implicit flow** for this client: Guacamole asks for an
  ID token and has no client secret.
- **People are matched by name.** Whoever comes from the provider as `guacadmin` is
  the admin of an install with the default `admin.username`. Set another name, and use
  a claim that people cannot change themselves.

The [remote-desktop-stack](https://quench-works.com/charts/remote-desktop-stack/) chart
installs all of this together with Keycloak.

## What the images leave out

guacd is built without the Kubernetes-exec protocol, and the web app ships only the
PostgreSQL and OpenID auth extensions. RDP runs on FreeRDP 2, as in upstream's own image.

## Values

| Key | Default | Meaning |
|---|---|---|
| `admin.username` | `guacadmin` | the admin's name, read on first install; may hold templates |
| `admin.password` | `""` | the admin's password, read on first install; empty generates one |
| `replicaCount` | `1` | web app replicas |
| `guacd.logLevel` | `info` | guacd log level |
| `extraEnvVars` | `[]` | extra Guacamole properties as environment variables |
| `postgresql.primary.persistence.size` | `8Gi` | database volume |
| `networkPolicy.enabled` | `true` | restrict guacd to the web app |
| `service.httpsPort` | `443` | HTTPS Service port (to 8443), only with `tls.enabled` |
| `tls.enabled` | `false` | Tomcat also serves HTTPS on 8443 beside HTTP (an init container adds a PEM connector to the image's server.xml; RSA key) |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice) |
| `tls.selfSigned.validityDays` | `365` | otherwise Helm generates a CA + certificate, kept across upgrades |

## Release gate

On kind, the gate installs the chart, logs in through the REST API as guacadmin with
the configured password, requires the default `guacadmin` password to be refused,
lists connections with the token, checks the link to an OpenID provider, and runs the protocol handshake against guacd for
RDP, VNC and SSH.

The chart depends on the `quench-common` chart from `oci://ghcr.io/quenchworks/charts`.
