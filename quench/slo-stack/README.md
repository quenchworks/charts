# Quenchworks slo-stack

An alert at "5% errors" is too loud for a service that may fail now and then, and too late for one that may not. Say instead
how often each service must work, for example "99.9% of the checkouts, over 30 days". What may still fail is its **error
budget**. This stack tells you when a service spends that budget too fast, and shows how much is left. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | reads the metrics of your services and computes the budgets |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

Write your first objective into `values.yaml`:

```yaml
objectives:
  - name: checkout
    percent: 99.9
    failed: rate(http_requests_total{app="shop", path="/checkout", code=~"5.."}[5m])
    all: rate(http_requests_total{app="shop", path="/checkout"}[5m])
```

```sh
helm install slo oci://ghcr.io/quenchworks/charts/slo-stack -n slo --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [slo]
      repeat_interval: 24h
    # one message per objective: the fast alert says it all
    inhibit_rules:
      - source_matchers: ['alertname = "BudgetBurnsFast"']
        target_matchers: ['alertname =~ "BudgetBurnsSlowly|BudgetSpent"']
        equal: [slo]
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#reliability"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## Write an objective

`failed` and `all` are Prometheus queries that count requests per second over 5 minutes. The sum over all Pods is taken for
you. `percent` is at least 95 and below 100.

Slow answers can count as failed too. With a histogram, this one says that 99% of the searches answer within half a second:

```yaml
  - name: search-speed
    percent: 99
    failed: >-
      sum(rate(http_request_duration_seconds_count{app="search"}[5m]))
      - sum(rate(http_request_duration_seconds_bucket{app="search", le="0.5"}[5m]))
    all: rate(http_request_duration_seconds_count{app="search"}[5m])
```

`le` must be one of the limits that the service itself counts, spelled the same way.

A changed objective takes effect without a restart, within a few minutes. If a query has a mistake, Prometheus keeps the old
objectives and `ConfigRefused` tells you.

## Where the metrics come from

**Pods** with these annotations are found in every namespace. They get the labels `namespace`, `pod` and `app`:

```yaml
prometheus.io/scrape: "true"
prometheus.io/port: "8080"       # default: every port of the Pod
prometheus.io/path: /metrics     # the default
```

**A Prometheus that you already have:** copy only the metrics that your objectives use.

```yaml
scrapeConfigs:
  - job_name: existing
    honor_labels: true
    metrics_path: /federate
    params:
      "match[]": ['http_requests_total{app="shop"}']
    static_configs:
      - targets: ["prometheus.monitoring:9090"]
```

`scrapeConfigs` takes every job that Prometheus knows, so it also reads services outside the cluster.

## The alerts

| Alert | When | What to do |
|---|---|---|
| `BudgetBurnsFast` | at this speed, the budget is gone in less than a week | look now |
| `BudgetBurnsSlowly` | the budget will not last until the end of the window | plan a repair for this week |
| `BudgetSpent` | the service failed more often than it may | hold back risky changes |
| `ObjectiveHasNoData` | the query for all requests returns nothing for 10 minutes | the service is gone, or the query is wrong |
| `ConfigRefused` | Prometheus refuses the changed objectives | correct the query |

The first two follow the
[multiwindow, multi-burn-rate method](https://sre.google/workbook/alerting-on-slos/#6-multiwindow-multi-burn-rate-alerts)
of the Google SRE workbook. A long window says that the failures matter, a short one that they still go on:

| Alert | Part of the budget that is spent | Windows |
|---|---|---|
| `BudgetBurnsFast` | 2% in one hour, or 5% in 6 hours | 1 hour and 5 minutes, or 6 hours and 30 minutes |
| `BudgetBurnsSlowly` | 10% in a day, or 10% in 3 days | 1 day and 2 hours, or 3 days and 6 hours |

- **After a repair** the fast alert ends within about 35 minutes.
- **Quiet services:** no alert for fewer than 10 failed requests (`minFailed`), because one failure of five is no trend.
- **The window** is 30 days. `windowDays` makes it shorter, and the limits follow.

Add your own rules under `ruleGroups`. The series to use are `slo:burn:1h`, `slo:budget_left:ratio` and `slo:errors:ratio`,
each with the label `slo`.

## What it cannot see

- **Requests that never arrive.** If DNS or the load balancer is broken, no service counts a failure. Measure at the gateway,
  or from outside with the [blackbox-exporter](https://quench-works.com/charts/blackbox-exporter/).
- **The time before the install.** A new objective starts with a full budget, and counts what it has seen so far.
  `BudgetSpent` waits for a day of data.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Storage

Prometheus keeps 35 days, on a volume of 10 GiB. At 8 GB it drops the oldest data, and the budget then covers fewer days
than you asked for. If many Pods carry the annotation, give it more of both: `prometheus.persistence.size`, and
`--storage.tsdb.retention.size` in `prometheus.config.extraArgs`.

## Access

The stack may list Pods in every namespace, and nothing else. It cannot read Secrets. A password written directly into the
environment of a Pod is part of that Pod, so the stack's ServiceAccount could read it there: keep passwords in Secrets.
