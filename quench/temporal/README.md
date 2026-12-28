# Quenchworks Temporal

Hardened [Temporal](https://temporal.io/), a durable workflow execution engine:
on a minimal, nonroot, CVE-gated image, cosign-signed (keyless / Sigstore) and pinned
by digest. This chart runs the
**single-binary all-in-one** server: one `temporal-server` process hosting all four
roles (frontend + history + matching + worker), backed by **PostgreSQL**.

All durable state lives in Postgres, so the server runs on a read-only root
filesystem. This chart bundles the Quenchworks PostgreSQL chart by default and can
also point at an external database.

Temporal uses **two databases**: the main store and the visibility store. A
schema-setup init container creates both and brings their schema to the latest version
with `temporal-sql-tool` each time a pod starts, before the server boots.

## Install

```bash
# self-contained: bundles in-cluster PostgreSQL with a generated password
helm install wf oci://ghcr.io/quenchworks/charts/temporal
```

## Connect

The frontend gRPC port `7233` is the main client/worker endpoint.

```bash
kubectl port-forward svc/wf-temporal 7233:7233
# point your SDK Client at 127.0.0.1:7233, namespace "default"
```

The `temporal` CLI and the Web UI are **separate** components (not in this image).
Register the namespaces your workers use with the standalone CLI:

```bash
temporal operator namespace create --address 127.0.0.1:7233 my-namespace
```

Metrics (Prometheus, tally) are on `:8000/metrics`:

```bash
kubectl port-forward svc/wf-temporal 8000:8000
curl -fsS http://127.0.0.1:8000/metrics
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/temporal \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each build also ships an SPDX SBOM and SLSA provenance attestation. Verify them
with `gh attestation verify oci://ghcr.io/quenchworks/images/temporal --owner quenchworks`.

## Values

| Key                                          | Default                               | Notes                                                                                     |
| -------------------------------------------- | ------------------------------------- | ----------------------------------------------------------------------------------------- |
| `image.repository`                           | `ghcr.io/quenchworks/images/temporal` |                                                                                           |
| `image.digest`                               | (CI-written)                          | Required. Charts pin by digest, never a tag.                                              |
| `image.pullPolicy`                           | `IfNotPresent`                        |                                                                                           |
| `nameOverride`                               | `""`                                  | Override the chart name in resource names.                                                |
| `replicaCount`                               | `1`                                   | Keep at 1 for the all-in-one server.                                                      |
| `numHistoryShards`                           | `512`                                 | Fixed at first schema setup; cannot change later without a fresh database.                |
| `postgresql.enabled`                         | `true`                                | Bundle the Quenchworks PostgreSQL subchart. Set `false` for `externalDatabase`.           |
| `postgresql.auth.username`                   | `temporal_user`                       | Bundled PG superuser/owner; must differ from the database name.                           |
| `postgresql.auth.password`                   | generated                             | Password of the bundled PG, in Secret `<release>-postgresql`.                                                         |
| `postgresql.auth.database`                   | `temporal`                            | Main store database, created by the bundled PG at init.                                   |
| `postgresql.primary.persistence.size`        | `8Gi`                                 | Bundled PG data volume.                                                                   |
| `databases.main`                             | `temporal`                            | Main store database name.                                                                 |
| `databases.visibility`                       | `temporal_visibility`                 | Visibility store; created by the schema-setup init container.                                        |
| `externalDatabase.host`                      | `""`                                  | Used when `postgresql.enabled=false`.                                                     |
| `externalDatabase.port`                      | `5432`                                |                                                                                           |
| `externalDatabase.user`                      | `temporal_user`                       | Must be able to create databases and schemas.                                             |
| `externalDatabase.password`                  | `""`                                  | Inline password, or use `existingSecret`.                                                 |
| `externalDatabase.existingSecret`            | `""`                                  | Secret holding the DB password.                                                           |
| `externalDatabase.existingSecretPasswordKey` | `password`                            | Key within `existingSecret`.                                                              |
| `schemaSetup.enabled`                        | `true`                                | Run the schema-setup init container.                                  |
| `schemaSetup.retries`                        | `60`                                  | Attempts while waiting for PostgreSQL to accept connections.                              |
| `schemaSetup.retryInterval`                  | `5`                                   | Seconds slept between attempts.                                                           |
| `temporalConfig`                             | (Postgres-backed default)             | Server config rendered through `tpl`, mounted at `/etc/temporal/config/production.yaml`.  |
| `dynamicConfig`                              | `{}`                                  | Runtime dynamic-config overrides; empty map is valid.                                     |
| `resources.requests`                         | `cpu 500m / mem 512Mi`                |                                                                                           |
| `resources.limits`                           | `cpu 2 / mem 2Gi`                     |                                                                                           |
| `service.type`                               | `ClusterIP`                           | `ClusterIP`, `NodePort`, or `LoadBalancer`.                                               |
| `service.grpcPort`                           | `7233`                                | Frontend gRPC (main client/worker port).                                                  |
| `service.httpPort`                           | `7243`                                | Frontend HTTP API.                                                                        |
| `service.metricsPort`                        | `8000`                                | Prometheus metrics (tally).                                                               |
| `tls.enabled` | `false` | frontend gRPC 7233 and HTTP API 7243 serve TLS only (`global.tls.frontend`); probes fall back to tcpSocket |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice) |
| `tls.selfSigned.validityDays` | `365` | otherwise Helm generates a CA + certificate, kept across upgrades |
| `serviceAccount.create`                      | `true`                                | Token automount is off.                                                                   |
| `serviceAccount.name`                        | `""`                                  | Use an existing ServiceAccount.                                                           |
| `rbac.create`                                | `false`                               | Minimal Role/RoleBinding.                                                                 |
| `networkPolicy.enabled`                      | `true`                                | Restricts ingress.                                                                        |
| `networkPolicy.allowExternal`                | `false`                               | Set `true` to allow frontend ingress from outside the namespace.                          |
| `podDisruptionBudget.enabled`                | `true`                                | `maxUnavailable: 1`.                                                                        |
| `ingress.enabled`                            | `false`                               | Create an Ingress for this chart. HTTP only.                                              |
| `ingress.className`                          | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`                        | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`                        | `null`                                | Backend port. Unset resolves `service.port`, then `service.ports.http` / `.https`.        |
| `ingress.hosts`                              | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                                | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

Plus the shared `quench-common` knobs: `podLabels`, `podAnnotations`,
`nodeSelector`, `affinity`, `tolerations`, `topologySpreadConstraints`,
`priorityClassName`, `schedulerName`, `terminationGracePeriodSeconds`,
`updateStrategy`, `extraEnvVars`, `extraEnvVarsCM`, `extraEnvVarsSecret`,
`extraVolumes`, `extraVolumeMounts`, `initContainers`, `sidecars`,
`lifecycleHooks`, `command`, `args`, `podSecurityContext`,
`containerSecurityContext`, and the probe overrides (`livenessProbe`,
`readinessProbe`,
`customLivenessProbe`/`customReadinessProbe`/`customStartupProbe`).

## Upgrading to Temporal 1.33

1.33 needs visibility schema 1.15. The init container applies it when the new pod starts, from
1.32 included. With `schemaSetup.enabled=false`, run `temporal-sql-tool update-schema` on the
visibility database yourself before upgrading.

If you set dynamic config, remove `system.visibilityEnableUnifiedQueryConverter` (the old
converter is gone) and note that `system.visibilityAllowList` now defaults to `false`.

## Database

By default the chart bundles PostgreSQL. Its password is generated into the Secret
`<release>-postgresql`; Temporal and the schema-setup init container read it from there. Because the
bundled PG only creates its application database when the database name differs from
both `postgres` and the superuser name, the defaults use a **distinct** user/db
(`temporal_user` / `temporal`). The bundled PG seeds the main store; the
schema-setup init container creates the visibility store (`temporal_visibility`).

Use an external database instead:

```yaml
postgresql:
  enabled: false
externalDatabase:
  host: postgres.example.com
  port: 5432
  user: temporal_user
  password: "..." # or existingSecret + existingSecretPasswordKey
databases:
  main: temporal
  visibility: temporal_visibility
```

The external user must be able to create databases and schemas.

## Configuration

The server config is the `temporalConfig` value (a Postgres-backed config rendered
through `tpl`, replacing the upstream sqlite sample). It is mounted at
`/etc/temporal/config/production.yaml`; `dynamicConfig` is mounted alongside. Edit
either and `helm upgrade`, the pod checksum annotation rolls the Deployment.

| Key                                            | Default                                   | Description                                        |
| ---------------------------------------------- | ----------------------------------------- | -------------------------------------------------- |
| `replicaCount`                                 | `1`                                       | Keep at 1 for the all-in-one server.               |
| `numHistoryShards`                             | `512`                                     | Fixed at first schema setup; cannot change later.  |
| `postgresql.enabled`                           | `true`                                    | Bundle the Quenchworks PostgreSQL chart.           |
| `postgresql.auth.{username,password,database}` | `temporal_user` / generated / `temporal`  | Bundled PG.                     |
| `databases.{main,visibility}`                  | `temporal` / `temporal_visibility`        | Store database names.                              |
| `externalDatabase.*`                           |,                                        | Used when `postgresql.enabled=false`.              |
| `schemaSetup.enabled`                          | `true`                                    | Run the schema-setup init container.                     |
| `service.{grpcPort,httpPort,metricsPort}`      | `7233` / `7243` / `8000`                  | Service ports.                                     |
| `networkPolicy.allowExternal`                  | `false`                                   | Allow frontend ingress from outside the namespace. |
| `podDisruptionBudget.enabled`                  | `true`                                    | PDB (`maxUnavailable: 1`).                           |

Standard quench-common knobs (`resources`, `nodeSelector`, `affinity`, `tolerations`,
`podSecurityContext`, `containerSecurityContext`, probe overrides, `extraEnvVars`,
`extraVolumes`/`extraVolumeMounts`, `sidecars`, `initContainers`, …) are also
supported.

## Scaling

This release ships the all-in-one server only. Scale-out, one Deployment per role
selected via the `SERVICES` env (`frontend`/`history`/`matching`/`worker`), is a
future chart capability.

## Security

- Runs as nonroot (uid 1001), read-only root filesystem, all capabilities dropped.
- Image pinned by digest and cosign-signed (keyless); see [Verify the image](#verify-the-image).
