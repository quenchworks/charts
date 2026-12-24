# Quenchworks volume-stack

A full volume stops a database, and Kubernetes gives no warning. This stack does: it measures every PersistentVolume in
use, sends an alert before one is full, and sorts them on one dashboard by how much is used and how long it will last.
Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | measures the volumes on every node, and finds the problem |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install volumes oci://ghcr.io/quenchworks/charts/volume-stack -n volume-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [namespace, persistentvolumeclaim]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#storage"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `VolumeAlmostFull` | less than `alerts.freePercent` (10) percent is free |
| `VolumeFullSoon` | at the speed of the last 6 hours, it is full within `alerts.fullWithinDays` (4) days. Quiet while more than 40% is free |
| `VolumeInodesAlmostGone` | less than `alerts.freePercent` percent of the inodes is free: many small files can fill a volume that still has space |
| `VolumeMonitoringDown` | the stack cannot read a node, so no other alert can fire for the volumes there |

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart.

To leave a volume out, send its alerts to nobody:

```yaml
    route:
      receiver: team
      routes:
        - matchers: ['namespace = "cache"', 'persistentvolumeclaim = "scratch"']
          receiver: nobody
    receivers:
      - name: nobody
```

## What it cannot see

- **Volumes that no Pod uses.** Kubernetes measures a volume only while it is mounted.
- **`hostPath` and `local-path` volumes.** Kubernetes does not measure them. This is what kind, k3s and minikube use by
  default. A volume that is missing from the dashboard is not watched.
- **Shared storage without a quota.** An NFS claim of 1 GB on a 500 GB server is measured as 500 GB.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list the nodes and read their metrics, and nothing else. It reads each kubelet directly on port 10250, so
the nodes must accept that connection. Most kubelets sign their own certificate, so it is not checked. If yours has one
from the cluster's CA, set `ca_file` in `prometheus.config.prometheusYaml`.
