# Quenchworks Arcane

Hardened [Arcane](https://github.com/getarcaneapp/arcane): a web UI for Docker hosts, managing containers, compose
projects, images, volumes and networks, with remote environments through agents. The image builds the Go server
with its SvelteKit UI embedded from the release tag on Wolfi, runs as uid 1001 on a read-only root filesystem with
its SQLite database on a volume, and is CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one Arcane with its data on a PVC, gives it a Docker API from a Podman sidecar or points it at a
Docker host of yours, and generates the encryption key Arcane seals stored credentials with and the first admin's
password.

## Install

```bash
helm install arcane oci://ghcr.io/quenchworks/charts/arcane -n arcane --create-namespace \
  --set appUrl=https://arcane.example.com
```

Sign in as `arcane`; read the password from the chart Secret (see the install notes). It only seeds the account on
first start: change it in the UI afterwards.

## The Docker API

Arcane manages whatever Docker API `DOCKER_HOST` points at. The default is a Podman sidecar serving the Docker API
on the pod's loopback only. It runs **privileged as root** (it creates namespaces, cgroups and bridges), so the
namespace's Pod Security admission must allow privileged pods. Its images and containers live on an emptyDir capped
by `docker.sidecar.storageSizeLimit` and go with the pod. To manage a lasting host, set
`docker.sidecar.enabled=false` and `docker.host` (for example `tcp://docker.example:2376`, with TLS settings via
`settings` and the certificates via `extraVolumes`).

## Configuration

| Value | Default | Notes |
|---|---|---|
| `appUrl` | `""` | Public URL (`ARCANE_APP_URL`) for links, OIDC redirects and agent enrollment |
| `adminUsername` | `arcane` | The admin created on first start |
| `adminPassword` | `""` | Generated when empty; seeds the admin on first start only. Must meet the password policy (upper, lower, number, symbol) or no admin is created |
| `secret.existingSecret` | `""` | A Secret with `admin-password` and `encryption-key` (32+ characters) |
| `docker.sidecar.enabled` | `true` | Privileged Podman sidecar serving the Docker API |
| `docker.host` | `""` | Your own Docker API when the sidecar is off |
| `persistence.size` | `2Gi` | SQLite database, projects and templates under `/app/data` |
| `settings` | `{}` | More settings as environment variables (`ARCANE_LOG_LEVEL`, `ARCANE_OIDC_*`, ...) |

Arcane runs one replica (SQLite on one volume), replaced with the Recreate strategy. Keep the encryption key: a new
one makes stored registry and Git credentials unreadable.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/arcane \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
