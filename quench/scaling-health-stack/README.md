# Quenchworks scaling-health-stack

An app can stop growing without anything failing. Its autoscaler has reached the maximum, or cannot read its metric, or
the quota of the namespace refuses the next Pod. You notice when the app is slow. This stack tells you before, for the
whole cluster, and also finds the disruption budgets that make every node drain wait forever. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reports every autoscaler, quota and disruption budget |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the ones that are stuck |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install scaling oci://ghcr.io/quenchworks/charts/scaling-health-stack -n scaling-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [namespace]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#apps"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `AutoscalerAtLimit` | an autoscaler runs its maximum and has wanted more for `alerts.atLimitAfterMinutes` (15) |
| `AutoscalerBroken` | an autoscaler has not been able to read its metric or change its target for 10 minutes |
| `QuotaAlmostFull` | `alerts.quotaPercent` (90) of the Pods, CPU, memory or storage of a quota are used |
| `PodsRefused` | Kubernetes refuses the new Pods of a Deployment: a full quota, a policy or a missing ServiceAccount |
| `DrainBlocked` | a disruption budget has let no Pod leave for `alerts.drainBlockedAfterMinutes` (30) |
| `ScalingMonitoringDown` | kube-state-metrics gives no data, so no other alert can fire |

These raise no alert, because somebody wanted them:

- an autoscaler at its **minimum**, or with the same minimum and maximum
- an autoscaler that is paused because its app was scaled to 0
- a quota of 0, which forbids something
- a disruption budget that matches no Pod

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart. To leave
a namespace out, send its alerts to nobody:

```yaml
    route:
      receiver: team
      routes:
        - matchers: ['namespace = "playground"']
          receiver: nobody
    receivers:
      - name: nobody
```

## What it cannot see

- **Whether the cluster has room for more nodes.** A Pod that finds no node raises an alert in
  [workload-stack](https://quench-works.com/charts/workload-stack/).
- **Refused Pods of a StatefulSet, DaemonSet or Job.** Kubernetes reports this only for Deployments. A full quota still
  raises `QuotaAlmostFull`.
- **Whether the maximum is the right one.** It compares with the number that you set.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list autoscalers, quotas, disruption budgets and Deployments, and nothing else. It cannot read Secrets. A
password written directly into the environment of a Deployment is part of that Deployment, so the stack's ServiceAccount
could read it there: keep passwords in Secrets.
