# Quenchworks backup-health-stack

A backup that fails does so in silence, and you find out on the day you need it. This stack reads the schedules and results
that your backup tools keep in Kubernetes, tells you when a backup failed, is too old or does not exist, and shows the age
of the newest good backup of everything on one dashboard. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reads the schedules and results of the backup tools |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the backups that failed or are too old |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install backups oci://ghcr.io/quenchworks/charts/backup-health-stack -n backup-watch --create-namespace -f values.yaml
```

There is nothing to list: it finds the tools by itself, in every namespace, from our charts or from upstream's.

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [tool, namespace]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#backups"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## What it watches

| Tool | A plan is |
|---|---|
| Velero | a `Schedule` that is not paused |
| K8up | a `Schedule` with a `backup` part |
| VolSync | a `ReplicationSource` with a schedule that is not paused |
| CloudNativePG | a `ScheduledBackup` that is not suspended |
| Longhorn | a volume with at least one backup, under the name of its claim |

A backup that you start by hand belongs to no plan, so it is not watched.

## The alerts

| Alert | When |
|---|---|
| `BackupFailed` | the last backup of a plan failed, also when Velero saved only a part |
| `BackupTooOld` | the newest good backup is older than 26 hours (`alerts.maxAgeHours`) |
| `NoGoodBackup` | a plan is older than that and has no good backup at all |
| `BackupStuck` | a backup has been running for more than 6 hours (`alerts.stuckAfterHours`) |
| `BackupStorageUnreachable` | Velero or Longhorn cannot reach its storage for 15 minutes |
| `NothingIsBackedUp` | no plan was found in the whole cluster |
| `BackupMonitoringDown` | kube-state-metrics gives no data, so no other alert can fire |

`BackupTooOld` is the one that counts: it also fires when the tool is switched off and no backup starts any more. 26 hours
fit a daily backup. Give a plan with another rhythm its own limit, by the names that the dashboard shows:

```yaml
alerts:
  limits:
    - { namespace: shop, plan: weekly, maxAgeHours: 170 }
```

Prometheus picks up a changed limit or rule by itself, without a restart. Add your own rules under `ruleGroups`.

## What it cannot see

- **Whether a backup can be restored.** A good result means that the tool was satisfied. Try a restore now and then.
- **Dumps that a CronJob makes.** That is what [cronjob-stack](https://quench-works.com/charts/cronjob-stack/) is for.
- **A Longhorn volume that never had a backup,** because Longhorn has no plan for it to show.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list the schedules, backups and storage locations of these five tools and the names of the installed resource
types, and nothing else. It cannot read Secrets, so it never sees the keys of your backup storage.
