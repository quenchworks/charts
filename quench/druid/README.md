# Quenchworks Apache Druid

Hardened [Apache Druid](https://druid.apache.org), a real-time analytics database for fast OLAP queries over event
data. CVE-gated, cosign-signed and pinned by digest. The image is the Apache binary distribution on a Java 25 runtime,
with no shell, as uid 1001 on a read-only root filesystem. It leaves out the Hadoop-backed extensions (HDFS, ORC,
Parquet, Kerberos) and the Google extension: every finding in the 39.0.0 distribution sits in those.

## Layout

This chart is Druid's single-server layout, the one upstream's quickstart runs: one pod with a container per process,
all on localhost and sharing one data volume.

| Container | Port | Role |
|---|---|---|
| `zookeeper` | 2181 | Service discovery (Quenchworks ZooKeeper image) |
| `coordinator` | 8081 | Coordinator, also the overlord; hosts the Derby metadata store |
| `broker` | 8082 | Plans and merges queries |
| `historical` | 8083 | Serves segments from the cache on the volume |
| `indexer` | 8091 | Runs ingestion tasks in-process |
| `router` | 8888 | Web console, SQL and the proxied APIs; the only port behind the Service |

It is one replica by design. For a cluster, move the metadata store to PostgreSQL and deep storage to S3 through
`properties`; the processes themselves still run in this one pod.

## Install

```bash
helm install olap oci://ghcr.io/quenchworks/charts/druid
kubectl port-forward svc/olap-druid 8888
kubectl get secret olap-druid -o jsonpath='{.data.admin-password}' | base64 -d
```

Open http://localhost:8888 and log in as `admin`, or query SQL:

```bash
curl -u admin:<password> -H 'Content-Type: application/json' \
  -d '{"query":"SELECT server_type FROM sys.servers"}' http://localhost:8888/druid/v2/sql
```

## Logins

`auth.enabled` (on by default) loads druid-basic-security. Druid creates `admin` and the internal `druid_system`
user with `auth.adminPassword` and `auth.internalPassword` on its first start (an empty metadata store) and does not
change them afterwards. Both are generated, and kept across upgrades, when empty. They reach Druid through
environment variables, never the ConfigMap. `/status/health` stays open for the probes.

## Configuration

| Key | Default | Description |
|---|---|---|
| `auth.enabled` | `true` | Basic auth on every API and the console |
| `auth.adminPassword` / `internalPassword` | `""` | First passwords; generated and kept when empty |
| `auth.existingSecret` | `""` | Read them from this Secret (keys `admin-password`, `internal-password`) |
| `extensions` | Kafka indexing, DataSketches, PostgreSQL metadata | `druid.extensions.loadList` |
| `properties` | `{}` | Druid properties for every process, e.g. `druid.metadata.storage.type: postgresql` |
| `<process>.javaOpts` | upstream nano-quickstart sizes | Heap and direct memory per process |
| `<process>.properties` | `{}` | Properties for one process, over `properties` |
| `historical.segmentCacheSize` | `5GiB` | Segment cache on the volume; keep it below `persistence.size` |
| `persistence.size` | `20Gi` | Data volume (Derby, local deep storage, segment cache, task files) |
| `service.port` | `8888` | Router Service port |

`<process>` is one of `coordinator`, `broker`, `historical`, `indexer`, `router`.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/druid \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
