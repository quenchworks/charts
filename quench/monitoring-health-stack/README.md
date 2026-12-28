# Quenchworks monitoring-health-stack

When Prometheus stops, all of its alerts stop with it, and nothing tells you. The same happens when a rule fails, or when
Alertmanager cannot send a message. This stack is a small second set of monitoring that watches the one you already have.
Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | reads the metrics of your Prometheus and Alertmanager servers and finds the trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you, on its own way out |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

List the servers to watch, and say who is told. In `values.yaml`:

```yaml
watch:
  prometheus: ["prometheus-server.monitoring:9090"]
  alertmanager: ["alertmanager.monitoring:9093"]

alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [alertname]
      repeat_interval: 24h
      routes:
        - matchers: ['alertname = "Watchdog"']
          receiver: heartbeat
          group_wait: 10s
          group_interval: 1m
          repeat_interval: 5m
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#platform"
            send_resolved: true
      - name: heartbeat
        webhook_configs:
          - url: https://hc.example.com/ping/<your check>
            send_resolved: false
```

```sh
helm install monitoring-health oci://ghcr.io/quenchworks/charts/monitoring-health-stack -n monitoring-watch --create-namespace -f values.yaml
```

- **Tell people another way than your main Alertmanager does.** If both use the same Slack token, one expired token
  silences both.
- **A server with several Pods needs one line for each Pod**, for example
  `prometheus-0.prometheus-operated.monitoring:9090`. Behind one Service, each read could reach another Pod.
- **https, a password or another path:** use `watch.scrapeConfigs`, with the label `watched: prometheus` or
  `watched: alertmanager` on each target.

## The heartbeat

The alert `Watchdog` is always active, and Alertmanager reports it to the `heartbeat` address every few minutes. Point it
at something **outside this cluster** that raises an alarm when the reports stop, such as
[Healthchecks](https://github.com/healthchecks/healthchecks): our `healthchecks` chart in another cluster, or a hosted
one. Without it, nobody notices when the whole cluster is down.

## The alerts

| Alert | When |
|---|---|
| `PrometheusDown`, `AlertmanagerDown` | a server has not answered for 2 minutes |
| `AlertsLost` | a Prometheus has no Alertmanager, or alerts did not reach it |
| `NotificationsFail` | Alertmanager gave up on a message |
| `RulesFail` | a rule ends in an error, so its alert cannot fire. A full disk causes this too |
| `ConfigRejected` | a server refused its new configuration and runs with the old one |
| `StoresNothing` | a Prometheus answers but stores no new data, for example because its disk is full |
| `TargetsLost` | a Prometheus reads `alerts.targetsLostPercent` (50) percent fewer targets than an hour ago |
| `NothingIsWatched` | the lists under `watch` are empty |
| `Watchdog` | always: this is the heartbeat |

Add your own rules under `ruleGroups`. Prometheus picks up a changed list, rule or limit by itself, without a restart.

## What it cannot see

- **A rule that is wrong but valid.** A typing error in a metric name gives no error and no alert.
- **A message that arrives but nobody reads.**
- **Its own cluster going down.** Only the heartbeat covers that.

The cluster test breaks real servers in each of these ways and checks that a healthy pair beside them stays quiet.
`TargetsLost` has a rule test instead, because it needs an hour.

## Access

The stack has no permissions in the Kubernetes API. It needs a network path to the servers on the list: if they have a
NetworkPolicy, allow the namespace of this stack.
