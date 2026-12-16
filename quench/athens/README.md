# Quenchworks Athens

Hardened [Athens](https://github.com/gomods/athens), a Go module proxy and cache: a `GOPROXY` server for private
modules, reproducible builds and fewer trips to upstream VCS hosts. CVE-gated, cosign-signed and pinned by digest.
The image is built from source and runs as uid 1001 on a read-only root filesystem. It carries the go command, git
and ssh, which Athens uses to fetch modules; mercurial, subversion and fossil are left out, so modules hosted on
those VCS cannot be fetched direct.

## Install

```bash
helm install athens oci://ghcr.io/quenchworks/charts/athens
export GOPROXY=http://athens.default:3000
```

## Configuration

Athens runs on its defaults plus `ATHENS_*` environment variables, with the cache on disk at
`/var/lib/athens/storage`. Any other setting from Athens' configuration reference goes in `extraEnvVars`.

| Key | Default | Description |
|---|---|---|
| `goEnv` | `[GOPROXY=direct]` | Environment for the go command Athens runs (`GOPRIVATE`, `GONOSUMDB`, ...) |
| `downloadMode` | `sync` | `sync`, `async`, `redirect`, `async_redirect`, `none`, `file:<path>` or `custom:<base64 HCL>` |
| `logLevel` | `info` | Athens log level |
| `persistence.enabled` | `true` | Keep the cache on a PersistentVolumeClaim (one replica per ReadWriteOnce volume) |
| `persistence.size` | `20Gi` | Cache volume size |
| `service.port` | `3000` | HTTP Service port |
| `ingress.enabled` | `false` | An Ingress in front of the Service |

Athens has no login: anyone who reaches it can make it download modules. Keep it behind the NetworkPolicy.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/athens \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
