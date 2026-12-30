# Quenchworks oCIS

Hardened [ownCloud Infinite Scale](https://github.com/owncloud/ocis): file sync and sharing with spaces, versions,
WebDAV and a web UI, needing no external database or identity provider. CVE-gated, cosign-signed and pinned by digest.
The image is built from source: the web UI with pnpm, embedded in the Go binary, running as uid 1001 on a read-only
root filesystem.

The chart runs one oCIS and keeps its config, generated secrets, metadata and files on one PVC at `/var/lib/ocis`.
The admin password comes from a Secret.

## Install

```bash
helm install ocis oci://ghcr.io/quenchworks/charts/ocis
kubectl port-forward svc/ocis-ocis 9200
```

Open https://localhost:9200 and sign in as `admin`. The password is in the `ocis-ocis` Secret, key `admin-password`.
oCIS reads it on the first start only: changing the Secret later does not change the admin password.

## Upgrading to oCIS 9 (chart 1.1)

Back up the volume first. oCIS 9 removes the `posix` and `owncloudsql` storage drivers. The chart uses neither, but if
you set `STORAGE_USERS_DRIVER` to one of them, stay on chart 1.0 until you have moved your files.

## Behind an Ingress

`ocisUrl` must be the https address in the browser: the built-in identity provider refuses an http URL, and sign-in
redirects go there. End TLS at the Ingress and let oCIS speak plain HTTP behind it:

```yaml
ocisUrl: https://cloud.example.com
proxyTls: false
ingress:
  enabled: true
  hosts: [{host: cloud.example.com, paths: [{path: /, pathType: Prefix}]}]
  tls: [{hosts: [cloud.example.com], secretName: ocis-tls}]
```

The server uploads to itself through `<url>/data`. The chart points that at the pod's own port, so uploads do not
leave the pod and come back through the Ingress.

## Configuration

| Key | Default | Description |
|---|---|---|
| `ocisUrl` | `""` | The https address users reach (`OCIS_URL`). Empty: `https://localhost:9200` |
| `proxyTls` | `true` | TLS on 9200 with a generated self-signed certificate. Off when TLS ends at an Ingress |
| `insecure` | `true` | Accept that self-signed certificate between oCIS services |
| `enableBasicAuth` | `false` | Username and password on WebDAV, for clients without OpenID Connect |
| `admin.password` | `""` | Admin password for the first start; generated and kept across upgrades when empty |
| `admin.existingSecret` | `""` | Your own Secret with the admin password (key `admin-password`) |
| `persistence.size` | `10Gi` | Config, secrets, metadata and files under `/var/lib/ocis` |
| `settings` | `{}` | More settings as environment variables (`OCIS_LOG_LEVEL`, ...) |
| `configSecret` | `""` | A Secret with config files such as `idp.yaml`, copied into the config directory at every start. Restart oCIS after a change |
| `service.port` | `9200` | Service port |

oCIS runs one replica: everything lives on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/ocis \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
