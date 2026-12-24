# Quenchworks node-health-stack

A node with a full disk, a hung kernel or a read-only file system takes its apps down with it, often without a clear
message. This stack watches every node, sends an alert when one is in trouble, and shows them all on one dashboard. Each
part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [node-problem-detector](https://github.com/kubernetes/node-problem-detector) | reads the kernel log of each node |
| [node-exporter](https://github.com/prometheus/node_exporter) | measures disks, memory, CPU and clock |
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reports what Kubernetes knows about each node |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the problems |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install nodes oci://ghcr.io/quenchworks/charts/node-health-stack -n node-health --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [node]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#cluster"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per cluster.

## The alerts

| Alert | When |
|---|---|
| `NodeNotReady` | not ready for `alerts.notReadyAfterMinutes` (5) |
| `NodeHasProblem` | the node reports too little memory, disk or process IDs, no network, a read-only file system, a kernel deadlock, a stopped XFS file system or a fatal hardware error |
| `NodeKernelProblem` | the kernel log shows a hung task, a crash, a disk or memory error. It ends 15 minutes after the last one |
| `NodeDiskAlmostFull` | less than `alerts.diskFreePercent` (10) of a disk is free |
| `NodeMemoryLow` | less than `alerts.memoryFreePercent` (5) of the memory is available |
| `NodeClockWrong` | nothing keeps the clock of the node right |
| `NodeNotMeasured` | node-exporter does not run on the node |
| `NodeMonitoringDown` | kube-state-metrics gives no data, so a failed node is not seen |

**Planned work:** `kubectl cordon` the node first. A cordoned node raises no `NodeNotReady`.

**After a repair**, a read-only file system, a kernel deadlock and a hardware error stay on the node until
node-problem-detector starts again. A reboot does that, or: `kubectl -n node-health delete pod -l
app.kubernetes.io/name=node-problem-detector --field-selector spec.nodeName=<node>`.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart.

## Together with other charts

- **[node-maintenance-stack](https://quench-works.com/charts/node-maintenance-stack/) also brings node-problem-detector.**
  Use one: set `node-problem-detector.enabled: false` here. The problems it reports on a node still raise `NodeHasProblem`.
  `NodeKernelProblem` needs the one from this stack.
- **A node-exporter that already runs can stay.** This one does not use a port of the node.

## Access

- **node-problem-detector runs as a privileged container,** because only that can read the kernel log. A namespace that
  enforces a Pod Security level needs `privileged`. It may change the status of nodes and write Events.
- **node-exporter** is not privileged and not root. It reads the file system of the node, read-only.
- **kube-state-metrics** may list nodes, and **Prometheus** may list the Pods of its own namespace. Nothing else.

## What it cannot see

- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.
- **Windows nodes:** only `NodeNotReady` and what Kubernetes itself reports.
- **A disk is measured, not predicted.** One that fills within minutes can be full before the alert.
