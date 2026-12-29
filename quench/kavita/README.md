# Quenchworks Kavita

Hardened [Kavita](https://github.com/Kareadita/Kavita), a reading server for comics, manga and ebooks with a web reader, progress sync and OPDS for reader apps. The image is built from source, nonroot, CVE-gated
and pinned by digest.

## Install

```bash
helm install my-kavita oci://ghcr.io/quenchworks/charts/kavita --set media.existingClaim=my-books
kubectl get secret my-kavita-kavita -o jsonpath='{.data.admin-password}' | base64 -d ; echo
```

Sign in as `admin` with that password, then add `/media`, or folders in it, as a
library.

## The administrator

By default Kavita makes the first person who opens it the administrator. This
chart closes that gap: the container `first-admin` creates `admin` before the server gets traffic, with a
generated password, and signs in once to prove it works. It leaves an
installation that already has its administrator alone, so upgrades never reset
the password.

## Sign-in with OpenID Connect

```yaml
openid:
  enabled: true
  name: Company login
  serverUrl: https://login.example.com/realms/main   # the issuer, https only
  clientId: kavita
  existingSecret: kavita-openid                      # key client-secret
settings:
  ASPNETCORE_FORWARDEDHEADERS_ENABLED: "true"        # behind an Ingress with TLS
```

Register `https://<address of Kavita>/signin-oidc` as the redirect address at the provider. Without the setting for forwarded headers,
Kavita takes its own address for `http`, and the provider refuses the sign-in.

A new installation then makes an account at the first sign-in and takes the rights from the claim `roles` of the token, each time
somebody signs in and when a token is renewed:

| Role | What it gives |
| --- | --- |
| `Login` | The sign-in. Without it nobody gets an account |
| `Admin` | Everything |
| `library-<name>` | The library with that name |
| `Download`, `Bookmark`, `Read Only`, ... | The rights with these names in Kavita |

`admin` keeps its rights whatever the provider says. Somebody with the verified address `admin.email` takes that account over at the first
sign-in. An existing installation keeps its own rules, under Settings, OpenID Connect.

The [library-stack](https://quench-works.com/charts/library-stack/) is this with a Keycloak, ready after one install.

## Your files

`media.existingClaim` is mounted at `/media`, read-only by default, so nothing
in Kavita can change or delete them. Set `media.readOnly=false` if you want it to.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/kavita \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/kavita \
  --owner quenchworks
```

## Values

| Key | Default | Notes |
| --- | --- | --- |
| `image.digest` | (CI-written) | Charts pin by digest, never a tag. |
| `replicaCount` | `1` | One server per volume; `0` stops it. |
| `media.existingClaim` | `""` | Your files. Empty: an empty folder. |
| `media.readOnly` | `true` | |
| `admin.password` | `""` | At least 8 characters. Empty: generated. |
| `admin.existingSecret` | `""` | A Secret with the key `admin-password`. |
| `admin.email` | `admin@example.com` | The email of that account. |
| `openid.*` | off | Sign-in with OpenID Connect, see above. |
| `persistence.enabled` / `.size` | `true` / `10Gi` | Settings, SQLite database, covers, backups and logs, at `/kavita/config`. |
| `persistence.existingClaim` | `""` | Use your own claim. |
| `settings` | `{}` | More environment variables. |
| `resources.limits.memory` | `2Gi` | About 400 MiB when idle. |
| `service.port` | `5000` | |
| `networkPolicy.enabled` | `true` | Ingress from the namespace only; `allowExternal: true` opens it. |
| `ingress.enabled`             | `false`                               | Create an Ingress. |
| `ingress.className`           | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                                | Backend port. Unset resolves `service.port`.        |
| `ingress.hosts`               | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped. Writable: the volume at `/kavita/config` and an `emptyDir` at `/tmp`.
