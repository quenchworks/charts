# Gravitee APIM

[Gravitee API Management](https://www.gravitee.io) (community edition) designs, secures and
publishes APIs. This chart runs its three parts on QuenchWorks images: the gateway, the
management API and the console UI, with a bundled MongoDB. All images are nonroot, run on a
read-only root filesystem, are CVE-gated at build, are cosign-signed and are pinned by digest.

Only the Apache-2.0 community plugins are in the images. The Enterprise plugins (Kafka,
MQTT, RabbitMQ and other message endpoints, SSE/WebSocket/webhook entrypoints, AI and MCP
proxies, and the policies that need a Gravitee license key) are removed at image build
time. HTTP and TCP proxy APIs with keyless, API key, JWT and OAuth2 plans work.

## Install

```sh
helm install apim oci://ghcr.io/quenchworks/charts/gravitee-apim
kubectl port-forward svc/apim-gravitee-apim-console 8080:8080
```

Open http://127.0.0.1:8080 and log in as `admin`. The password is generated on the first
install and kept across upgrades:

```sh
kubectl get secret apim-gravitee-apim -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

The console's nginx proxies `/management` and `/portal` to the management API, so one
address serves the UI and the API it calls. With `ingress.enabled`, `ingress.consoleHost`
routes `/`, `/management` and `/portal`, and `ingress.gatewayHost` routes to the gateway.

APIs you deploy are served by the gateway Service on port 8082.

## Values

| Key | Default | Meaning |
|---|---|---|
| `admin.password` | `""` | admin password; empty generates one (key `admin-password` of the chart Secret) |
| `admin.existingSecret` | `""` | read the admin password from your own Secret (`admin.existingSecretKey`) |
| `nodeApi.password` | `""` | basic-auth password of the internal node API (user `admin`, ports 18082/18083) |
| `jwtSecret` | `""` | signs console and portal sessions; empty generates 64 characters |
| `encryptionSecret` | `""` | 32 characters, encrypts API properties; shared by gateway and API |
| `database` | `gravitee` | MongoDB database name |
| `mongodb.enabled` | `true` | bundled MongoDB; `false` plus `externalMongodb.uri` or `externalMongodb.existingSecret` |
| `gateway.replicaCount` | `1` | gateway replicas; they share state through MongoDB |
| `gateway.javaOpts`, `api.javaOpts` | `""` | extra JVM flags (`JAVA_TOOL_OPTIONS`); the heap is 70% of the memory limit |
| `gateway.extraEnv`, `api.extraEnv` | `[]` | any Gravitee setting as a `gravitee_<path>` env var |
| `tls.enabled` | `false` | the gateway (8082) serves HTTPS only from the PEM pair at `/tls`; management API and console stay HTTP in the release. The generated certificate names the release fullname and `localhost`; add `<release>-gravitee-apim-gateway` and your hosts with `tls.certManager.dnsNames` (also applied to the Helm-generated certificate) |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice) |
| `tls.selfSigned.validityDays` | `365` | otherwise Helm generates a CA + certificate, kept across upgrades |
| `console.enabled` | `true` | the admin UI |
| `ingress.*` | off | one Ingress with a console host and a gateway host |

The management API reads a gravitee.yml from this chart (ConfigMap), not the image's stock
file, which defines four demo users with published passwords. Only `admin` exists.

## Upgrading to API Management 4.14 (chart 1.2)

Back up MongoDB first. The management API changes the data on its first start, and an older
version cannot read it afterwards. The upgrade goes from 4.12 straight to 4.14. Check these
before you upgrade:

- **Elasticsearch over HTTPS:** the certificate is now checked. For a self-signed cluster, set
  `ssl.truststore` in your configuration, or analytics stop.
- **Path mappings** of v4 APIs may only hold letters, digits and `: / . _ -`. An API with
  another one, such as `/users/*`, cannot be saved until you fix it.
- **Kafka clients** older than 2.1 are refused by the Kafka gateway.
- **Data logging masking** rules with a `path` now mask each event of a stream.

The full list is in
[Gravitee's breaking changes](https://documentation.gravitee.io/apim/release-information/breaking-changes-and-deprecations).

## Not included

- Elasticsearch: analytics and request logs are off (`repositories.analytics.type: none`)
  and the gateway's Elasticsearch reporter is disabled. Point both at your own cluster with
  `api.extraEnv` and `gateway.extraEnv` to turn them on.
- The developer portal UI. The portal REST API (`/portal`) runs in the management API.
- The SQL Server JDBC driver (the PostgreSQL and MariaDB drivers ship for a JDBC repository).

The bundled MongoDB does not start on Linux kernels 6.19 through 7.0.13: mongod detects them and exits,
because its bundled TCMalloc is incompatible with those kernels (MongoDB production notes,
SERVER-121912). Kernel 7.0.14 or later, or 6.18 or earlier, avoids it.
