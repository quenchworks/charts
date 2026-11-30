# Quenchworks HydraDB

> ### Licence: Elastic License 2.0, not open source
>
> HydraDB is **source-available** under the **Elastic License 2.0**, which is **not**
> OSI-approved. You may run it for yourself and your organisation. You may **not** provide it
> to third parties as a hosted or managed service, and you may not remove or work around its
> licence key checks.
>
> Open alternatives for a graph database: **Neo4j Community** (GPL-3.0) and **Apache AGE**
> (Apache-2.0, a PostgreSQL extension).

Graph database on object storage (SlateDB on S3 or a local volume) with OpenCypher over Bolt
and an HTTP query API. The image is built from source on Wolfi: graph-node, graph-indexer and
the falkor-dump-import tool, against SuiteSparse GraphBLAS, LAGraph and libcypher-parser built
from pinned sources. It is minimal, nonroot, CVE-gated, cosign-signed and pinned by digest.

**Usage reporting is off.** Upstream sends anonymous usage to `telemetry.hydradb.com` by
default; this image and chart set `GRAPH_USAGE_REPORT_ENABLED=false`. `usageReport.enabled`
opts back in.

## Install

```bash
helm install graph oci://ghcr.io/quenchworks/charts/hydradb
```

One node, the graph on a 10Gi PVC, a generated bearer token, plaintext inside the namespace.

## Connect

| Port | Service port | What |
| --- | --- | --- |
| Bolt | 7687 | Neo4j drivers: any username, the token as the password |
| HTTP | 8443 | `POST /v1/graphs/{graph}/query`, `GET /healthz` |
| Admin | 9090 | `GET /readyz`, `GET /livez`, `GET /metrics` (plaintext, no auth) |

```bash
TOKEN=$(kubectl get secret graph-hydradb -o go-template='{{index .data "auth-token"}}' | base64 -d)
kubectl port-forward svc/graph-hydradb 8443:8443 &
curl -s http://127.0.0.1:8443/v1/graphs/default/query \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"cell_id":"cell-0","query":"MERGE (a {id: 1})-[:KNOWS]->(b {id: 2})"}'
```

The graph is `default` and the cell is `cell-0` unless you set `GRAPH_ID`, `GRAPH_CELL_ID` and
`GRAPH_CELLS` through `extraConfig`. HydraDB speaks a subset of OpenCypher; upstream's
`USING-HYDRADB.md` lists what it rejects.

## Storage

| `objectStore.provider` | Where the graph lives |
| --- | --- |
| `local` (default) | The PVC at `/var/lib/hydradb`. |
| `aws` | An S3 bucket, or any S3-compatible store through `objectStore.aws.endpoint` (MinIO, SeaweedFS, Garage). Credentials come from `objectStore.aws.existingSecret` (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) or the pod's ambient identity. |

With `aws` the pod keeps only a disposable cache, so `persistence.enabled: false` is fine. With
`local` and `persistence.enabled: false`, **the graph is lost when the pod is replaced.**

```yaml
objectStore:
  provider: aws
  aws:
    bucket: graphs
    endpoint: http://minio.minio.svc:9000
    allowHttp: true
    existingSecret: graph-s3
persistence:
  enabled: false
```

The read cache (`cache.diskBytes` on an emptyDir capped at `cache.sizeLimit`, plus
`cache.memoryBytes` in RAM) refills from storage after a restart. Upstream's on-disk default is
8 GiB; the chart sets 1 GiB.

## Single node

This chart runs one graph-node. HydraDB scales out with its own Bolt proxy, writer leases and
an indexer over a shared bucket; that shape is not modelled here. The image ships
`graph-indexer` and `falkor-dump-import` for those who run it themselves.

## Auth

`auth.token` empty (default) generates a 48-character token once and keeps it across upgrades.
graph-node refuses a token under 32 characters, and the schema does too. Bring your own with
`auth.existingSecret` (key `auth.existingSecretKey`, default `auth-token`). The node reads the
token at start, so the chart restarts it when the generated Secret changes.

## TLS

Off by default. `tls.enabled: true` makes Bolt and the query API TLS-only with the certificate
at `/tls`: from `tls.existingSecret`, a cert-manager Certificate, or a Helm-generated CA (the
default). Drivers then use `neo4j+s://`, or `neo4j+ssc://` for the generated CA. The admin
port stays plaintext.

## Sizing

The defaults (250m to 2 CPU, 512Mi to 2Gi) fit a small graph. Upstream sizes production nodes
at 2 to 8 CPU and 4 to 16 GiB. GraphBLAS matrices and the block cache live in memory, so raise
`resources.limits.memory` with the graph.

## Release gate

Every release installs the chart in kind and must: write an edge with Cypher over HTTP and read
it back, refuse a wrong token, keep the edge after the pod is replaced, log no usage report,
then serve the same read over TLS with the chart CA and refuse plaintext.
