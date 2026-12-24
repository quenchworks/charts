# Quenchworks queue-health-stack

A stuck queue makes no noise. The app that reads it hangs, orders and e-mails wait, and the first to notice is a customer.
This stack watches the Kafka, RabbitMQ and NATS JetStream servers you list, tells you when messages wait and nobody reads
them, and shows every queue on one dashboard. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [kafka_exporter](https://github.com/danielqsj/kafka_exporter), [prometheus-nats-exporter](https://github.com/nats-io/prometheus-nats-exporter) | ask each Kafka and NATS server, one small Pod for each. RabbitMQ needs none |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the queues in trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## 1. Let it read the servers

**Install it in the namespace of the servers.** The numbers of RabbitMQ and NATS have no login, so our charts show them
to that namespace only. Two of the charts need one value:

| Server | Chart value | `address` |
|---|---|---|
| Kafka | none | `events-kafka:9092`, or several brokers with a comma between them |
| RabbitMQ | `metrics.enabled: true` (chart 1.3 or newer) | the **headless** Service: `tasks-rabbitmq-headless:15692` |
| NATS | `networkPolicy.allowMonitoring: true` | the **headless** Service: `jobs-nats-headless:8222` |

For a server from elsewhere: RabbitMQ needs its `rabbitmq_prometheus` plugin, NATS its monitoring port (`-m 8222`).

## 2. Install

`values.yaml`:

```yaml
servers:
  - name: events
    type: kafka                 # kafka, rabbitmq or nats
    address: events-kafka:9092
  - name: tasks
    type: rabbitmq
    address: tasks-rabbitmq-headless:15692
    maxWaiting: 500             # warn earlier than alerts.maxWaiting for this one
alerts:
  ignoreQueues: ".*dead-letter" # queues that nobody reads on purpose
```

```sh
helm install queues oci://ghcr.io/quenchworks/charts/queue-health-stack -n shop -f values.yaml
```

A Kafka with a login also needs `username`, `existingSecret` and, for SCRAM, `saslMechanism`.

**Nobody is told until you add a receiver.** For example, a Slack channel:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [server]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#queues"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | Servers | When |
|---|---|---|
| `QueueServerDown` | all | no answer for `alerts.downAfterMinutes` (3) |
| `NobodyReads` | all | messages wait, and for `alerts.notReadMinutes` (15) none is finished. On RabbitMQ: no reader is connected |
| `TooManyWaiting` | all | more than `alerts.maxWaiting` (10000) messages wait in one queue for 10 minutes |
| `PublishersBlocked` | RabbitMQ | it is almost out of disk or memory and holds every app that publishes |
| `ReplicasMissing` | Kafka | partitions miss a copy for 10 minutes, because a broker is gone or slow |
| `StorageAlmostFull` | NATS | `alerts.storagePercent` (85) of the JetStream storage is used. At 100% every publish fails |

A job that works on one message for longer than 15 minutes looks like a reader that hangs: raise `notReadMinutes`.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule, limit or server by itself, without a restart.

## What it cannot see

- **A RabbitMQ reader that is connected but hangs.** RabbitMQ counts readers, not finished messages. Such a queue grows
  until `TooManyWaiting`.
- **A Kafka topic that no consumer group has ever read.** Without a group there is no position to count from.
- **Which message is broken.** It names the queue; the log of the reader has the reason.
- **One lost node of a RabbitMQ or NATS cluster.** The others still answer.
  [workload-stack](https://quench-works.com/charts/workload-stack/) warns about Pods that do not come back.
- **A full Kafka disk.** [volume-stack](https://quench-works.com/charts/volume-stack/) warns before a volume is full.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Good to know

- For a NATS cluster, list every server with the address of that one Pod, such as `jobs-nats-0.jobs-nats-headless:8222`.
  Each queue is counted once, by its leader.
- The dashboard names a queue `topic/consumer group` for Kafka and `stream/consumer` for NATS.
- Only Pods in the namespace of the stack can read the exporters' metrics.
