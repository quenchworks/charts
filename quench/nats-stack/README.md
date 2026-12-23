# Quenchworks nats-stack

NATS with JetStream, ready to manage from Kubernetes and to monitor. One install of three charts, each on a
CVE-gated image:

| Component | What it does |
|---|---|
| [NATS](https://github.com/nats-io/nats-server) | messaging, with JetStream for messages that must survive a restart |
| [JetStream controller (NACK)](https://github.com/nats-io/nack) | creates streams, consumers and key-value buckets from Kubernetes resources |
| [Prometheus exporter](https://github.com/nats-io/prometheus-nats-exporter) | server and JetStream metrics on port 7777 |

## Install

```sh
helm install messaging oci://ghcr.io/quenchworks/charts/nats-stack -n messaging --create-namespace
```

```yaml
apiVersion: jetstream.nats.io/v1beta2
kind: Stream
metadata: { name: orders }
spec: { name: orders, subjects: ["orders.>"], storage: file }
---
apiVersion: jetstream.nats.io/v1beta2
kind: Consumer
metadata: { name: orders-worker }
spec: { streamName: orders, durableName: orders-worker, ackPolicy: explicit }
```

**Deleting a `Stream` resource deletes the stream and its messages on the server.**

Clients connect to `nats://nats:4222` from the same namespace. The server's name is fixed so that the other two
components can find it, so install the stack once per namespace.

## Access

NATS runs without a login by default, and a NetworkPolicy lets only pods in the release namespace connect. Before
you set `nats.networkPolicy.allowExternal=true`, set up authentication. The policy needs a network plugin that
enforces it.

## Values

| Value | Default | Meaning |
|---|---|---|
| `nats.persistence.size` | `8Gi` | the volume for JetStream |
| `nats.networkPolicy.allowMonitoring` | `true` | lets the exporter read the monitoring port |
| `nats-jetstream-controller.enabled` | `true` | the controller |
| `nats-jetstream-controller.natsUrl` | `nats://nats:4222` | the server it manages |
| `prometheus-nats-exporter.enabled` | `true` | the exporter |
| `prometheus-nats-exporter.serviceMonitor.enabled` | `false` | a ServiceMonitor for the Prometheus Operator |
| `<component>.*` | | every value of that component's own chart |

Each chart's README has the details: [nats](https://github.com/quenchworks/charts/tree/main/quench/nats),
[nats-jetstream-controller](https://github.com/quenchworks/charts/tree/main/quench/nats-jetstream-controller),
[prometheus-nats-exporter](https://github.com/quenchworks/charts/tree/main/quench/prometheus-nats-exporter).

## Release gate

On a kind cluster, a `Stream` and a `Consumer` resource become ready. A message is published to the stream, the
server is restarted, and the same message is read back. The exporter then reports the stream. NetworkPolicies are on.
