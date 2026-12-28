# Dawarich

[Dawarich](https://dawarich.app) is a self-hosted location history: import from Google Takeout,
OwnTracks, Overland, GPX and more, then browse maps, trips and stats. This chart runs its web
server and its sidekiq worker on the QuenchWorks image, with the bundled PostgreSQL on the
`postgis` image and Valkey (or external ones). Both processes are nonroot, run on a read-only root
filesystem, are CVE-gated at build, are cosign-signed and are pinned by digest.

## Install

```sh
helm install dawarich oci://ghcr.io/quenchworks/charts/dawarich \
  --set hosts={tracks.example.org}
```

List every host name you reach Dawarich at in `hosts`: Rails refuses other Host headers
(localhost and 127.0.0.1 always work, for port-forwards). Behind TLS, set `protocol=https`.

The first start migrates the database, loads the country boundaries into PostGIS and creates the
admin `admin.email` (default `admin@dawarich.local`). Its password is generated once:

```sh
kubectl get secret dawarich-dawarich -o jsonpath='{.data.admin-password}' | base64 -d
```

Unlike upstream's compose setup, there is no `demo@dawarich.app` account with a published
password.

Phones post locations to the API with the key on the account page, for example OwnTracks at
`https://tracks.example.org/api/v1/owntracks/points?api_key=<key>`.

Back up the Secret `dawarich`: losing `secret-key-base` signs everyone out and breaks encrypted
columns.

## External database

Set `postgresql.enabled=false` and fill `externalDatabase`. The database needs PostGIS
available, and the user needs the right to run `CREATE EXTENSION postgis` on the first migration
(or create the extension beforehand). The `postgis` image works with the postgresql chart:
`--set image.repository=ghcr.io/quenchworks/images/postgis --set image.digest=<digest>`.

## Values

| Key | Default | Description |
|---|---|---|
| `image.repository` | `ghcr.io/quenchworks/images/dawarich` | |
| `image.digest` | pinned | Image digest, rewritten on every image release |
| `hosts` | `[]` | Host names Dawarich is reached at |
| `protocol` | `http` | `https` behind TLS: Rails forces HTTPS and secure cookies |
| `timezone` | `UTC` | `TIME_ZONE` for the app |
| `admin.email` | `admin@dawarich.local` | First admin, created on the first start |
| `secrets.existingSecret` | `""` | Your own Secret with `secret-key-base` and `admin-password` |
| `web.replicaCount` / `web.resources` | `1` / see values | Web server |
| `sidekiq.replicaCount` / `sidekiq.resources` / `sidekiq.extraArgs` | `1` / see values / `[]` | Background jobs (imports, stats, reverse geocoding) |
| `extraEnvVars`, `extraEnvVarsCM`, `extraEnvVarsSecret` | empty | Extra environment, for example `PHOTON_API_HOST` or `STORAGE_BACKEND` |
| `postgresql.enabled` | `true` | Bundled PostgreSQL on the postgis image |
| `externalDatabase.*` | | Host, port, database, username, password or existingSecret |
| `valkey.enabled` | `true` | Bundled Valkey |
| `externalRedis.*` | | Host, port, password or existingSecret |
| `persistence.enabled` / `size` / `accessModes` / `existingClaim` | `true` / `10Gi` / `[ReadWriteOnce]` / `""` | Uploaded files under `storage/` |
| `ingress.enabled` / `host` / `tls` | `false` / `""` / `[]` | |
| `networkPolicy.enabled` | `true` | |

## Not included

The poster renderer (map posters) uses a prebuilt MapLibre native addon and is left out of the
image; everything else works without it.

## Upgrading to Dawarich 1.26

- For OIDC, remove `OIDC_REDIRECT_URI`: a login now returns to the address it started on, which has
  to be one of the `hosts`.
- After the upgrade, background jobs repair the tracks of the last 12 months. Expect extra load on
  instances with a long history.
