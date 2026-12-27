# Quenchworks api-health-stack

One broken webhook can stop every deploy in a cluster, and only the person who tried sees the message. This stack watches
the Kubernetes API itself: its webhooks, its extensions, its errors and its answer time. It also tells you when something
still calls an API that a coming Kubernetes version removes. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | reads the metrics of every API server and finds the trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install api-health oci://ghcr.io/quenchworks/charts/api-health-stack -n api-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [alertname]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#platform"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). One
installation watches the whole cluster.

## The alerts

| Alert | When |
|---|---|
| `WebhookBlocksRequests` | a webhook did not answer `alerts.webhookFailures` (3) times in 10 minutes, and Kubernetes refused the requests |
| `WebhookSkipped` | the same, but Kubernetes let the requests through without the webhook |
| `ApiExtensionDown` | an APIService, for example the one of metrics-server, has been down for 5 minutes |
| `ApiErrors` | `alerts.errorPercent` (5) of all requests end in a server error |
| `ApiSlow` | 1 of 100 requests takes longer than `alerts.slowSeconds` (1) |
| `RemovedApiInUse` | something called an API that has a removal version. It stays until the API server restarts |
| `ApiMonitoringDown` | the API server gives no metrics, so no other alert can fire |

A webhook that refuses a request on purpose, such as a policy that says no, raises no alert. The dashboard counts those
refusals separately.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart.

## What it cannot see

- **Who calls a removed API.** The API server reports only that somebody did. Its audit log has the name.
- **etcd, the scheduler and the controller manager.** Many managed clusters hide them.
- **If the API is completely down.** Kubernetes then keeps this stack running, and `ApiMonitoringDown` fires. If the whole
  cluster is down, no alert goes out: watch the cluster from outside as well.

The cluster test causes each alert for real, except `RemovedApiInUse` and `ApiMonitoringDown`. The first has a rule test,
because a current cluster has nothing to cause it with.

## Access

The stack may read `/metrics` of the API server. In the namespace `default`, where Kubernetes lists its API servers, it
may also list EndpointSlices, Services and Pods. It cannot read Secrets.
