# Quenchworks Passbolt

Hardened [Passbolt CE](https://github.com/passbolt/passbolt_api), the open source password manager for
teams, end-to-end encrypted with OpenPGP. CVE-gated, cosign-signed and pinned by digest. The image is
the release with its composer dependencies and the PECL gnupg extension built against Wolfi's gpgme,
served by php-fpm 8.4 behind a from-source nginx, on a nonroot Wolfi base.

## Install

```bash
helm install passbolt oci://ghcr.io/quenchworks/charts/passbolt --set fullBaseUrl=https://passbolt.example.com
kubectl port-forward svc/passbolt-passbolt 8080
```

Create the first administrator. The command prints a setup link; open it in a browser with the
Passbolt extension installed:

```bash
kubectl exec deploy/passbolt-passbolt -c passbolt -- \
  /var/www/passbolt/bin/cake passbolt register_user -u you@example.com -f First -l Last -r admin
```

`fullBaseUrl` must match the URL in the browser. The extension needs HTTPS for anything but
localhost: use `tls.enabled` or an Ingress with a certificate.

## Email

Passbolt sends account setup and recovery links by email; the image runs the email queue every
minute. Point it at your SMTP server:

```yaml
settings:
  EMAIL_DEFAULT_FROM: passbolt@example.com
  EMAIL_TRANSPORT_DEFAULT_HOST: smtp.example.com
  EMAIL_TRANSPORT_DEFAULT_PORT: "587"
  EMAIL_TRANSPORT_DEFAULT_TLS: "true"
extraEnvVarsSecret: passbolt-smtp   # EMAIL_TRANSPORT_DEFAULT_USERNAME / _PASSWORD
```

## Database

By default the chart runs the bundled MariaDB subchart. For an external MySQL or MariaDB:

```yaml
mariadb:
  enabled: false
externalDatabase:
  host: mariadb.db
  database: passbolt
  user: passbolt
  existingSecret: passbolt-db
  existingSecretPasswordKey: password
```

An init container waits for the database; the image installs the schema on the first start and
migrates it on every later one.

## Server key and storage

One PersistentVolumeClaim holds `/var/lib/passbolt`: the GnuPG home, the server OpenPGP key and the
JWT key pair. The server key is generated on the first start; back up `/var/lib/passbolt/gpg`. Losing
it means a new server key that every user's extension has to accept again.

To bring your own key, put `serverkey.asc` and `serverkey_private.asc` (ASCII armored, no passphrase)
in a Secret and set `serverKey.existingSecret`.

## TLS

Passbolt is served over plain HTTP by nginx. With `tls.enabled` a caddy sidecar terminates HTTPS on
8443 (Service port `service.httpsPort`) and proxies to it over localhost; set `fullBaseUrl` to the
https address. The certificate comes from `tls.existingSecret`, else a cert-manager `Certificate`,
else a Helm-generated CA (`ca.crt` in the Secret `<fullname>-tls`).

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/passbolt \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `fullBaseUrl` | `http://localhost:8080` | The URL users reach Passbolt at |
| `serverKey.existingSecret` | `""` | Secret with your server key; empty generates one |
| `serverKey.email` | `passbolt@example.com` | Email the generated server key is issued to |
| `settings` | sender and SMTP host | More Passbolt environment variables |
| `mariadb.enabled` | `true` | Bundled MariaDB |
| `externalDatabase.*` | | External MySQL or MariaDB |
| `persistence.size` | `1Gi` | The keys volume |
| `service.port` | `8080` | HTTP Service port |
| `service.httpsPort` | `443` | HTTPS Service port, only with `tls.enabled` |
| `tls.enabled` | `false` | caddy sidecar serves HTTPS on 8443 |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` (2nd choice) |
| `proxy.image.digest` | (pinned) | the TLS sidecar image |
