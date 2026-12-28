# Quenchworks Appsmith

Hardened [Appsmith CE](https://github.com/appsmithorg/appsmith), a low-code builder for internal
tools (forms, tables and dashboards over databases and APIs), CVE-gated, cosign-signed and pinned
by digest. The Java server and the Node RTS are built from source; the editor UI is the upstream
release build, taken by digest. Caddy, the RTS and the server share one nonroot container on a
Wolfi base.

## Install

```bash
helm install appsmith oci://ghcr.io/quenchworks/charts/appsmith
kubectl port-forward svc/appsmith-appsmith 8080:80
```

Open `http://localhost:8080`. The first sign-up becomes the instance admin. The first start takes a
few minutes.

## Databases

By default the chart deploys a one-member MongoDB replica set (Appsmith uses transactions, which
need a replica set) and Valkey. Appsmith reads both passwords from those charts' own Secrets. For
failover, set `mongodb.ha.replicaCount: 3`.

To use your own: `mongodb.enabled: false` with `externalMongodb.existingSecret` (a `mongodb://` or
`mongodb+srv://` URL under `mongodb-url`), and `valkey.enabled: false` with
`externalRedis.existingSecret` (a `redis://` URL under `redis-url`). The image is built for MongoDB
only; PostgreSQL is not supported. A custom MongoDB or Valkey password must be URL-safe, since it
goes into the connection URL as is.

## Encryption keys

Appsmith encrypts saved datasource credentials with a password and salt. The chart generates both
into the Secret `<fullname>` and keeps them across upgrades (or takes `encryption.password` /
`encryption.salt` / `encryption.existingSecret`). Back that Secret up together with MongoDB: without
it the saved credentials cannot be read.

## Not included

The Databricks datasource plugin is left out: it bundles a closed JDBC driver with old shaded
libraries that cannot be patched. Telemetry is off by default (`telemetry.disabled`).

## Storage

`/appsmith-stacks` holds Git-connected app repositories, on a PersistentVolumeClaim. Apps and
users live in MongoDB. One replica with `Recreate`.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/appsmith \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `encryption.password` / `salt` / `existingSecret` | generated | datasource credential encryption |
| `telemetry.disabled` | `true` | `APPSMITH_DISABLE_TELEMETRY` |
| `mongodb.enabled` | `true` | bundled MongoDB replica set |
| `mongodb.ha.replicaCount` | `1` | replica set members (3 for failover) |
| `externalMongodb.existingSecret` / `existingSecretKey` | `""` / `mongodb-url` | external MongoDB URL |
| `valkey.enabled` | `true` | bundled Valkey |
| `externalRedis.existingSecret` / `existingSecretKey` | `""` / `redis-url` | external Redis URL |
| `persistence.size` | `5Gi` | the `/appsmith-stacks` volume |
| `resources` | 1536Mi / 3Gi memory | the JVM takes most of it |
| `service.port` | `80` | Service port (the container listens on 8000) |
| `ingress.enabled` | `false` | an Ingress to the Service |
| `extraEnvVars` | `[]` | more Appsmith settings, e.g. mail or SSO |
