# Quenchworks Kellnr

Hardened [Kellnr](https://github.com/kellnr/kellnr), a private crate registry for Rust: `cargo publish` to it, read
it as a sparse index, optionally cache crates.io, browse it in a web UI. CVE-gated, cosign-signed and pinned by digest.
The image is built from source with the UI embedded and runs with no shell as uid 1001 on a read-only root filesystem.
It carries no Rust toolchain, so Kellnr's rustdoc generation is not available.

## Install

```bash
helm install crates oci://ghcr.io/quenchworks/charts/kellnr
kubectl port-forward svc/crates-kellnr 8000
kubectl get secret crates-kellnr -o jsonpath='{.data.admin-token}' | base64 -d
```

```toml
# ~/.cargo/config.toml
[registries.kellnr]
index = "sparse+http://crates-kellnr.default.svc:8000/api/v1/crates/"
```

`cargo login --registry kellnr <token>`, then `cargo publish --registry kellnr`. `origin` must be the address cargo
reaches Kellnr on, since it goes into the index's download URLs: by default the Service; behind an Ingress set the
public host, port 443 and https.

## The first admin

Kellnr creates `admin` with `admin.password` and `admin.token` on its first start (an empty database) and does not
change them afterwards. Both are generated, and kept across upgrades, when empty. Change the password and create other
users and tokens in the UI.

## Configuration

| Key | Default | Description |
|---|---|---|
| `admin.password` / `admin.token` | `""` | First admin's password and API token; generated and kept when empty |
| `admin.existingSecret` | `""` | Read them from this Secret (keys `admin-password`, `admin-token`) |
| `origin.hostname` / `port` / `protocol` | Service, `service.port`, `http` | The address in download URLs |
| `settings` | `{}` | More settings as `section__key: value`, e.g. `registry__auth_required: true`, `proxy__enabled: true` |
| `persistence.size` | `20Gi` | Data volume (SQLite database, index, crate files) |
| `service.port` | `8000` | HTTP Service port |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/kellnr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
