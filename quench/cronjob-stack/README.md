# Quenchworks cronjob-stack

Kubernetes says nothing when a CronJob fails, does not start or was left suspended. This stack does: it watches every
CronJob in the cluster, sends an alert, and shows the last good run of each on one dashboard. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reads the state of CronJobs and Jobs, and may read nothing else |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the problem |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install cron oci://ghcr.io/quenchworks/charts/cronjob-stack -n cron-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [namespace, cronjob]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#jobs"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `CronJobFailed` | the last run did not succeed, also when its Job was already deleted. A good run ends it, and so does a good run that you start by hand |
| `CronJobLate` | a run should have started `alerts.lateAfterMinutes` (5) ago and did not. With `concurrencyPolicy: Forbid`, a run that hangs causes this |
| `CronJobRunsLong` | one run has been going for `alerts.longAfterMinutes` (360) |
| `CronJobSuspended` | suspended for `alerts.suspendedAfterHours` (24) |
| `CronJobMonitoringDown` | the stack itself gets no data, so no other alert can fire |

To leave a CronJob out, label it:

```sh
kubectl label cronjob <name> cronjob-stack/alerts=off
```

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart.

## What it cannot see

- **A job that ends with exit code 0 counts as good.** If a backup script hides its errors, this stack cannot know.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.
- After you start a suspended CronJob again, `CronJobLate` can fire until its next run.

## Already have Prometheus?

Then you may not need the stack: copy the rules from
[`files/rules.yml`](https://github.com/quenchworks/charts/blob/main/quench/cronjob-stack/files/rules.yml) and replace the
three words in capitals with your limits. They need kube-state-metrics.
