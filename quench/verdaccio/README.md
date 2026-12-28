# Quenchworks Verdaccio

Hardened [Verdaccio](https://github.com/verdaccio/verdaccio), a private npm registry and caching proxy for npmjs.
CVE-gated, cosign-signed and pinned by digest. The image installs Verdaccio from its published npm tarball onto
Node 26 with install scripts off, and runs with no shell as uid 1001 on a read-only root filesystem.

## Install

```bash
helm install verdaccio oci://ghcr.io/quenchworks/charts/verdaccio
kubectl port-forward svc/verdaccio-verdaccio 4873
kubectl get secret verdaccio-verdaccio -o jsonpath='{.data.admin-password}' | base64 -d
npm login --auth-type=legacy --registry http://localhost:4873/    # user admin
npm publish --registry http://localhost:4873/
```

## Users

Users come from an htpasswd file in a Secret, mounted read-only. The chart writes one admin user (bcrypt); its
password is generated, and kept across upgrades, when `auth.admin.password` is empty. To manage users yourself,
put a whole htpasswd file (bcrypt entries) in a Secret and set `auth.existingSecret`.

Self-registration (`npm adduser` creating an account) is off: `auth.maxUsers: -1`. Upstream's default lets anyone
who reaches the registry register.

## Configuration

`config` is Verdaccio's [config.yaml](https://www.verdaccio.org/docs/configuration/). The chart sets `storage`,
`plugins` and `auth` to its own mounts; everything else is passed through.

| Key | Default | Description |
|---|---|---|
| `auth.admin.username` | `admin` | The user the chart writes |
| `auth.admin.password` | `""` | Its password; generated and kept when empty |
| `auth.existingSecret` | `""` | A Secret holding your own htpasswd file (key `auth.existingSecretKey`) |
| `auth.maxUsers` | `-1` | Self-registration limit; -1 turns it off |
| `config.uplinks` | npmjs | Registries Verdaccio proxies and caches |
| `config.packages` | read: all, publish: authenticated | Access rules per package pattern |
| `persistence.size` | `20Gi` | Storage for published and cached packages |
| `service.port` | `4873` | HTTP Service port |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/verdaccio \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
