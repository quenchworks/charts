# Quenchworks matrix-stack

Team chat on [Matrix](https://matrix.org), an open standard. One install of the server, the web app and the database,
already connected, each on a CVE-gated image:

| Component | What it does |
|---|---|
| [Synapse](https://github.com/element-hq/synapse) | the homeserver: users, rooms, messages, federation |
| [Element Web](https://github.com/element-hq/element-web) | the chat app in the browser |
| PostgreSQL | Synapse's database |

## Install

You need two addresses: one for Synapse and one for Element. Both go through your ingress controller.

```yaml
# values.yaml
synapse:
  serverName: example.com                          # user IDs: @alice:example.com
  publicBaseurl: https://matrix.example.com/
  ingress:
    enabled: true
    hosts: [{ host: matrix.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [matrix.example.com], secretName: matrix-tls }]
element-web:
  ingress:
    enabled: true
    hosts: [{ host: chat.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [chat.example.com], secretName: chat-tls }]
```

```sh
helm install chat oci://ghcr.io/quenchworks/charts/matrix-stack -n chat --create-namespace -f values.yaml
kubectl -n chat exec -it deploy/chat-synapse -- \
  register_new_matrix_user -c /tmp/homeserver.yaml --admin http://localhost:8008
```

The second command asks for a name and a password and makes the first user. Then open Element and sign in.

## Before you use it

- **`serverName` cannot change once users exist.** It is part of every user and room ID.
- **Back up Synapse's volume and PostgreSQL.** The volume has the signing key, which is the server's identity, and
  the uploaded files. The messages are in PostgreSQL.
- Nobody can sign up by default. `synapse.enableRegistration=true` lets anyone in.
- To talk to other Matrix servers, `https://<serverName>/.well-known/matrix/server` must point at Synapse: see the
  [synapse chart](https://github.com/quenchworks/charts/tree/main/quench/synapse).
- Element reads its settings at start. After a change to `publicBaseurl` or `elementConfig`, restart it:
  `kubectl rollout restart deploy/<release>-element-web`.
- One name is fixed: install the stack once per namespace.

## Values

| Value | Default | Meaning |
|---|---|---|
| `synapse.serverName` | none, required | the domain in user IDs |
| `synapse.publicBaseurl` | none, required | where browsers reach Synapse |
| `synapse.enableRegistration` | `false` | anyone may sign up |
| `synapse.persistence.size` | `10Gi` | the volume for the signing key and uploads |
| `synapse.postgresql.primary.persistence.size` | `8Gi` | the volume for the database |
| `synapse.config` | `{}` | more Synapse settings |
| `element-web.enabled` | `true` | the web app |
| `elementConfig` | `{}` | more settings for Element's `config.json` |
| `synapse.*`, `element-web.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, the test takes the server's address from the settings that Element serves. Two users sign in there.
One invites the other to a room and sends a message, and the other reads it. After Synapse and PostgreSQL restart, the
message is still there. A user that was not created cannot sign up.
