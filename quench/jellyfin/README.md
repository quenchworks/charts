# Quenchworks Jellyfin

Hardened [Jellyfin](https://github.com/jellyfin/jellyfin), a media server for movies, music, books and live TV with web, mobile and TV apps. The image is built from source, nonroot, CVE-gated
and pinned by digest.

## Install

```bash
helm install my-jellyfin oci://ghcr.io/quenchworks/charts/jellyfin --set media.existingClaim=my-media
kubectl get secret my-jellyfin-jellyfin -o jsonpath='{.data.admin-password}' | base64 -d ; echo
```

Sign in as `admin` with that password, then add `/media`, or folders in it, as a
library.

## The administrator

By default Jellyfin lets the first person who opens it finish the setup and become the administrator. This
chart closes that gap: the container `first-admin` creates `admin` before the server gets traffic, with a
generated password, and signs in once to prove it works. It leaves an
installation that already has its administrator alone, so upgrades never reset
the password.

## Your files

`media.existingClaim` is mounted at `/media`, read-only by default, so nothing
in Jellyfin can change or delete them. Set `media.readOnly=false` if you want it to.

## Know before you put it online

**Video files can be fetched without signing in by anyone who knows an item's
ID.** The library itself needs a login; the stream address does not. This is how
Jellyfin 12.4 behaves (we checked it on this image), not something the chart can
switch off. If that matters to you, keep Jellyfin behind a VPN or a proxy that
asks for a login.

There is no graphics card support in the image. Players that can play your files
as they are need no conversion.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/jellyfin \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/jellyfin \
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
| `persistence.enabled` / `.size` | `true` / `20Gi` | Settings, SQLite database, metadata, plugins and logs, at `/config`. |
| `persistence.existingClaim` | `""` | Use your own claim. |
| `settings` | `{}` | More environment variables. |
| `cache.sizeLimit` | `10Gi` | Image cache and converted video at `/cache`; it can be rebuilt. |
| `resources` | 4 CPU / 4Gi limit | Video is converted in software: raise the CPU if your players need it. |
| `service.port` | `8096` | |
| `networkPolicy.enabled` | `true` | Ingress from the namespace only; `allowExternal: true` opens it. |
| `ingress.enabled`             | `false`                               | Create an Ingress. |
| `ingress.className`           | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                                | Backend port. Unset resolves `service.port`.        |
| `ingress.hosts`               | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped. Writable: the volume at `/config` and emptyDirs at `/cache` and `/tmp`.
