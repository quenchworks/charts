# Quenchworks synapse

Hardened [Synapse](https://github.com/element-hq/synapse): the Matrix homeserver for decentralised chat, with the
client API, federation and the admin API. The image builds the Python app and its Rust extension from source (the
crates are scanned) on Wolfi's Python natives. It runs as uid 1001 on a read-only root filesystem and is CVE-gated at
build, cosign-signed and pinned by digest.

The chart runs one pod on the bundled QuenchWorks PostgreSQL (initialised with C collation, as Synapse requires).
The image writes Synapse's config from the chart's settings at every start. The registration shared secret, the
macaroon key and the form secret are generated into a Secret and kept on upgrade. The signing key, the server's
identity, is generated once onto the data volume. Open registration is off.

## Install

```bash
helm install chat oci://ghcr.io/quenchworks/charts/synapse \
  --set serverName=example.com --set publicBaseurl=https://matrix.example.com/ \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=matrix.example.com' \
  --set 'ingress.hosts[0].paths[0].path=/' --set 'ingress.hosts[0].paths[0].pathType=Prefix' \
  --set 'ingress.tls[0].hosts[0]=matrix.example.com' --set 'ingress.tls[0].secretName=matrix-tls'
kubectl exec deploy/chat-synapse -- register_new_matrix_user -c /tmp/homeserver.yaml --admin -u admin http://localhost:8008
```

`serverName` is the domain in user IDs (`@alice:example.com`) and cannot change once users exist. When the server
name and the host serving Synapse differ, serve these from `https://example.com/`:

- `/.well-known/matrix/server`: `{"m.server": "matrix.example.com:443"}` (federation)
- `/.well-known/matrix/client`: `{"m.homeserver": {"base_url": "https://matrix.example.com"}}` (clients)

## Configuration

| Key | Default | What it does |
|---|---|---|
| `serverName` | required | The Matrix server name |
| `publicBaseurl` | `https://<serverName>/` | The URL clients reach the client API at |
| `enableRegistration` | `false` | Open sign-up; off means users come from the shared secret or the admin API |
| `secret.existingSecret` | `""` | A Secret with `registration-shared-secret`, `macaroon-secret-key` and `form-secret` |
| `config` | `{}` | More Synapse config as YAML, loaded after the generated one (a key here wins) |
| `metrics.enabled` | `false` | Prometheus metrics on port 19090 (`/_synapse/metrics`) |
| `persistence.size` | `10Gi` | One volume for the signing key and the media store |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*` (C collation required) |
| `ingress.*` | off | Synapse has no TLS listener: terminate TLS at the Ingress |

Back up the data volume with the database. A lost signing key changes the server's identity to other servers.

Workers (separate processes for sync, federation and media) are not wired; one process serves everything.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/synapse \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
