# Apicurio Registry

[Apicurio Registry](https://www.apicur.io/registry/) stores and versions API and schema
artifacts: Avro, Protobuf, JSON Schema, OpenAPI, AsyncAPI, GraphQL and more. It applies
validity and compatibility rules on every new version and serves a Confluent-compatible API,
so Kafka serializers and deserializers can use it as their schema registry. This chart runs it
on the QuenchWorks apicurio-registry image. The image is nonroot, CVE-gated at build,
cosign-signed and pinned by digest.

## Install

```sh
helm install registry oci://ghcr.io/quenchworks/charts/apicurio-registry
kubectl port-forward svc/registry-apicurio-registry 8080:8080
curl http://127.0.0.1:8080/apis/registry/v3/system/info
```

| Endpoint | Path on port 8080 |
|---|---|
| Registry API v3 | `/apis/registry/v3` |
| Confluent-compatible API | `/apis/ccompat/v7` |

Health (`/health/ready`, `/health/live`) and metrics (`/metrics`) are on the management port 9000.

## Storage

| `storage` | Where artifacts live | Replicas |
|---|---|---|
| `h2` (default) | an in-memory H2 database, lost on restart | 1 |
| `postgresql` | PostgreSQL: bundled (`postgresql.enabled=true`) or `externalDatabase` | `replicas` |

The registry creates and upgrades its own tables at startup. For an external database set
`externalDatabase.url` (for example `jdbc:postgresql://pg.data.svc:5432/apicurio`) and
`externalDatabase.existingSecret` holding the username and password.

```sh
helm install registry oci://ghcr.io/quenchworks/charts/apicurio-registry \
  --set storage=postgresql --set postgresql.enabled=true
```

## Authentication

Upstream ships with authentication off, and so does this chart: anyone who reaches the Service
can create, change and delete artifacts. Keep the Service internal until you turn on OIDC, for
example against Keycloak, through `extraEnvVars`:

```yaml
extraEnvVars:
  - name: QUARKUS_OIDC_TENANT_ENABLED
    value: "true"
  - name: QUARKUS_OIDC_AUTH_SERVER_URL
    value: https://keycloak.example.com/realms/registry
  - name: QUARKUS_OIDC_CLIENT_ID
    value: registry-api
  - name: APICURIO_AUTH_ROLE_BASED_AUTHORIZATION
    value: "true"
```

Roles, owner-only authorization and anonymous read access are covered in the
[upstream documentation](https://www.apicur.io/registry/docs/).

## TLS

`tls.enabled=true` adds an HTTPS listener on `service.httpsPort` (8443) beside plain HTTP. The
certificate comes from `tls.existingSecret`, a cert-manager Certificate
(`tls.certManager.enabled`), or a Helm-generated CA and certificate.

## Values

| Key | Default | Meaning |
|---|---|---|
| `storage` | `h2` | `h2` or `postgresql` |
| `postgresql.enabled` | `false` | install the bundled QuenchWorks PostgreSQL |
| `externalDatabase.url` | `""` | JDBC URL of an existing PostgreSQL |
| `externalDatabase.existingSecret` | `""` | Secret with its username and password |
| `replicas` | `1` | ignored for `h2` |
| `javaOpts` | `-XX:MaxRAMPercentage=70 -Djava.io.tmpdir=/tmp` | JVM options |
| `extraEnvVars` | `[]` | extra environment, for example the OIDC settings above |
| `resources` | 512Mi to 1Gi memory | container resources |
| `service.port` / `managementPort` | `8080` / `9000` | API and health ports |
| `tls.enabled` | `false` | native HTTPS listener |

The image is `ghcr.io/quenchworks/images/apicurio-registry`, pinned by digest in `values.yaml`.
