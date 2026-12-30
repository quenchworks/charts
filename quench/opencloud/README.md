# Quenchworks OpenCloud

Hardened [OpenCloud](https://github.com/opencloud-eu/opencloud): file sync and sharing with spaces, versions,
WebDAV and a web UI, needing no external database or identity provider. CVE-gated, cosign-signed and pinned by digest.
The image is built from source: the web UI and the sign-in page with pnpm, embedded in the Go binary, running as uid
1001 on a read-only root filesystem.

The chart runs one OpenCloud and keeps its config, generated secrets, metadata and files on one PVC at `/var/lib/opencloud`.
The admin password comes from a Secret.

## Install

```bash
helm install opencloud oci://ghcr.io/quenchworks/charts/opencloud
kubectl port-forward svc/opencloud-opencloud 9200
```

Open https://localhost:9200 and sign in as `admin`. The password is in the `opencloud-opencloud` Secret, key `admin-password`.
OpenCloud reads it on the first start only: changing the Secret later does not change the admin password.

## Behind an Ingress

`publicUrl` must be the https address in the browser: the built-in identity provider refuses an http URL, and sign-in
redirects go there. End TLS at the Ingress and let OpenCloud speak plain HTTP behind it:

```yaml
publicUrl: https://cloud.example.com
proxyTls: false
ingress:
  enabled: true
  hosts: [{host: cloud.example.com, paths: [{path: /, pathType: Prefix}]}]
  tls: [{hosts: [cloud.example.com], secretName: opencloud-tls}]
```

The server uploads to itself through `<url>/data`. The chart points that at the pod's own port, so uploads do not
leave the pod and come back through the Ingress.

## Configuration

| Key | Default | Description |
|---|---|---|
| `publicUrl` | `""` | The https address users reach (`OC_URL`). Empty: `https://localhost:9200` |
| `proxyTls` | `true` | TLS on 9200 with a generated self-signed certificate. Off when TLS ends at an Ingress |
| `insecure` | `true` | Accept that self-signed certificate between OpenCloud services |
| `enableBasicAuth` | `false` | Username and password on WebDAV, for clients without OpenID Connect |
| `admin.password` | `""` | Admin password for the first start; generated and kept across upgrades when empty |
| `admin.existingSecret` | `""` | Your own Secret with the admin password (key `admin-password`) |
| `persistence.size` | `10Gi` | Config, secrets, metadata and files under `/var/lib/opencloud` |
| `settings` | `{}` | More settings as environment variables (`OC_LOG_LEVEL`, ...) |
| `configSecret` | `""` | A Secret with config files such as `idp.yaml`, copied into the config directory at every start. Restart OpenCloud after a change |
| `service.port` | `9200` | Service port |

OpenCloud runs one replica: everything lives on a ReadWriteOnce volume.

This chart follows the rolling releases of OpenCloud. Upstream recommends its production line, which this chart does
not offer yet, where stability matters more than new features. `helm uninstall` keeps the volume and the Secret.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/opencloud \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
