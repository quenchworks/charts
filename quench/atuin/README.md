# Quenchworks Atuin sync server

[Atuin](https://github.com/atuinsh/atuin) keeps shell history in SQLite and syncs it between machines.
`atuin-server` is its sync server; this chart runs it self-hosted. Clients encrypt history before upload,
so the server only ever stores ciphertext. QuenchWorks builds the server from source onto a minimal,
nonroot, CVE-gated image, cosign-signed and pinned by digest.

## Install

```bash
helm install atuin oci://ghcr.io/quenchworks/charts/atuin --set openRegistration=true
```

On each machine, set `sync_address` in `~/.config/atuin/config.toml` to the server's address, run
`atuin register` once (then `atuin login` on the others) and `atuin sync`. Turn registration off again
once your account exists:

```bash
helm upgrade atuin oci://ghcr.io/quenchworks/charts/atuin --reset-then-reuse-values --set openRegistration=false
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `openRegistration` | `false` | Allow new sign-ups |
| `database.existingSecret` | `""` | Secret with a `postgres://` or `mysql://` URI; empty is SQLite on the data volume |
| `database.uriKey` | `uri` | Key of the URI in that Secret |
| `settings` | `{}` | More `ATUIN_*` settings, e.g. `ATUIN_MAX_HISTORY_LENGTH` |
| `persistence.size` | `1Gi` | The data volume (the SQLite database) |
| `replicaCount` | `1` | Keep 1 with SQLite; more replicas need PostgreSQL or MySQL |
| `service.port` | `8888` | Service port |
| `networkPolicy.allowExternal` | `true` | `false` admits only pods in the release's namespace |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/atuin:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
