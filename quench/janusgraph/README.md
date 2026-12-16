# JanusGraph

[JanusGraph](https://janusgraph.org) is a distributed graph database queried with
[Apache TinkerPop](https://tinkerpop.apache.org) Gremlin. This chart runs JanusGraph Server on the
QuenchWorks janusgraph image. The image is nonroot, CVE-gated at build, cosign-signed and pinned by
digest. It carries the CQL, BerkeleyDB and in-memory backends with Elasticsearch and Lucene
indexes; the OLAP graph computer (Spark, Hadoop) and the HBase, Bigtable and Solr integrations are
not in the image.

## Install

```sh
helm install graph oci://ghcr.io/quenchworks/charts/janusgraph
kubectl port-forward svc/graph-janusgraph 8182:8182
curl http://127.0.0.1:8182/ -d '{"gremlin":"g.addV(\"person\").property(\"name\",\"ada\").iterate(); g.tx().commit(); g.V().count()"}'
```

Gremlin clients connect to `ws://<release>-janusgraph:8182/gremlin`. The graph is `graph` and its
traversal source is `g`. The same port answers Gremlin over HTTP.

## Storage and index

| `storage` | Where the graph lives | Pods |
|---|---|---|
| `berkeleyje` (default) | BerkeleyDB on the chart's volume | 1 |
| `cql` | Cassandra or ScyllaDB (`cql.hostname`) | `replicas` |
| `inmemory` | the pod's memory, lost on restart | 1 |

| `index` | Mixed index (full text, geo, ranges) |
|---|---|
| `lucene` (default) | on the volume, with `storage=berkeleyje` only |
| `elasticsearch` | `elasticsearch.hostname` |
| `none` | composite indexes only |

A cluster that scales out:

```sh
helm install graph oci://ghcr.io/quenchworks/charts/janusgraph \
  --set storage=cql --set cql.hostname=cassandra.data.svc \
  --set index=elasticsearch --set elasticsearch.hostname=elasticsearch.search.svc \
  --set replicas=3
```

When the CQL cluster needs a login, put `username` and `password` in a Secret and set
`cql.existingSecret`. The password reaches JanusGraph through the environment, not the ConfigMap.
Any other graph setting goes in `graphProperties`, for example
`--set graphProperties.ids\.block-size=100000`.

## Authentication

Gremlin Server runs without authentication, as upstream ships it: anyone who reaches the Service can
read and change the graph, and Gremlin scripts run on the server. Keep the Service internal.

## Values

| Key | Default | Meaning |
|---|---|---|
| `storage` | `berkeleyje` | `berkeleyje`, `cql` or `inmemory` |
| `index` | `lucene` | `lucene`, `elasticsearch` or `none` |
| `cql.hostname` / `port` / `keyspace` | `""` / `9042` / `janusgraph` | the Cassandra or ScyllaDB cluster |
| `cql.localDatacenter` | `datacenter1` | the driver's local datacenter |
| `cql.existingSecret` | `""` | Secret with `username` and `password` |
| `elasticsearch.hostname` / `port` | `""` / `9200` | the Elasticsearch cluster |
| `graphProperties` | `{}` | extra lines for graph.properties |
| `persistence.size` | `8Gi` | the BerkeleyDB and Lucene volume (kept on uninstall) |
| `replicas` | `1` | used with `storage=cql` |
| `javaOpts` | `-XX:MaxRAMPercentage=60 ...` | JVM options |
| `resources` | 1Gi to 2Gi memory | container resources |

The image is `ghcr.io/quenchworks/images/janusgraph`, pinned by digest in `values.yaml`.
