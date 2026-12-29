# Quenchworks Dockge

Hardened [Dockge](https://github.com/louislam/dockge): a web UI to manage docker compose stacks. Write and edit
compose files, start, stop, update and restart stacks, and follow their logs in the browser. The image builds it
from the release tag: the Vue frontend with vite and the TypeScript backend bundled with esbuild, so it runs on plain
node (upstream runs the sources through tsx), with the docker compose plugin built from source. It runs as uid 1001
on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install dockge oci://ghcr.io/quenchworks/charts/dockge -n dockge --create-namespace \
  --set docker.host=tcp://docker.example.internal:2376
```

The chart creates the account `admin` before the server takes a visitor. Its password:

```bash
kubectl get secret -n dockge dockge-dockge -o jsonpath='{.data.password}' | base64 -d
```

An account that is already there stays as it is.

## Docker

Dockge needs a Docker daemon; without one it starts and cannot run stacks. Two ways in:

- `docker.host`: a remote daemon as `DOCKER_HOST`. Stacks live on the data volume under `/app/data/stacks`.
- `docker.socket.enabled`: the node's socket through hostPath, with `docker.socket.groupId` set to the socket's group
  on the node. Compose then reads bind mounts from the node, so stacks are kept in `docker.socket.stacksHostPath`
  (`/opt/stacks`) on the node, mounted at the same path in the pod. This gives the pod control of the node's Docker,
  which is root on the node in practice: pin the pod (`nodeSelector`) to a node you dedicate to it.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `auth.username` / `auth.password` | `admin` / generated | The first account (6 characters or more, letters and digits) |
| `auth.existingSecret` | `""` | A Secret with the key `password` instead |
| `docker.host` | `""` | `DOCKER_HOST` of a remote daemon |
| `docker.socket.enabled` | `false` | Mount the node's Docker socket (hostPath) |
| `docker.socket.groupId` | `null` | The socket's group id on the node; required with the socket |
| `docker.socket.stacksHostPath` | `/opt/stacks` | Node path for stacks, same path in the pod |
| `enableConsole` | `false` | The console tab (a shell in the container) |
| `settings` | `{}` | More environment variables (`DOCKGE_HOSTNAME`, `DOCKER_TLS_VERIFY`) |
| `persistence.size` | `1Gi` | `/app/data`: database, settings and (without the socket) stacks |

Dockge runs one replica: its database is on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/dockge \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
