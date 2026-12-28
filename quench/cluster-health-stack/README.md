# Quenchworks cluster-health-stack

The most useful alerts for a Kubernetes cluster in one chart, with one place to set who is told. It has the alerts and
dashboards of six of our stacks, on one Prometheus, one Alertmanager and one Grafana. It requests 712 MiB of memory; the six
stacks together request 3784 MiB. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | reads the numbers and finds the trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboards |
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reports the state of apps, jobs, autoscalers and nodes |
| [node-exporter](https://github.com/prometheus/node_exporter), [node-problem-detector](https://github.com/kubernetes/node-problem-detector) | report disks, memory, the clock and kernel trouble, on every node |

## Install

```sh
helm install cluster-health oci://ghcr.io/quenchworks/charts/cluster-health-stack -n cluster-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [alertname, namespace]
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

## The groups

Each group works like its single stack, whose README describes every alert:

| Group | It tells you about | Single stack |
|---|---|---|
| `workloads` | apps that crash, do not start, use too much memory or have no node | [workload-stack](https://quench-works.com/charts/workload-stack/) |
| `cronjobs` | CronJobs that fail, do not run, run too long or are suspended | [cronjob-stack](https://quench-works.com/charts/cronjob-stack/) |
| `scaling` | autoscalers at their limit, full quotas, budgets that block node drains | [scaling-health-stack](https://quench-works.com/charts/scaling-health-stack/) |
| `volumes` | volumes that are almost full, or will be in a few days | [volume-stack](https://quench-works.com/charts/volume-stack/) |
| `nodes` | nodes that fail, full disks, low memory, a wrong clock, kernel trouble | [node-health-stack](https://quench-works.com/charts/node-health-stack/) |
| `api` | broken webhooks, API extensions that are down, API errors and slow answers | [api-health-stack](https://quench-works.com/charts/api-health-stack/) |

Turn a group off, or change its limits, under `alerts`:

```yaml
alerts:
  api:
    enabled: false
  volumes:
    freePercent: 15
```

Prometheus picks up the change by itself, without a restart. Add your own rules under `ruleGroups`.

Four of the single stacks have an alert of their own for a kube-state-metrics that is down. Here one alert,
`ClusterMonitoringDown`, stands for all of them.

## Move from the single stacks

The names and limits of the alerts are the same, but the limits sit one level deeper: `alerts.brokenAfterMinutes` of
workload-stack is `alerts.workloads.brokenAfterMinutes` here. Install this stack, move your receiver and limits, and
uninstall the single stacks. While both run, you get each message twice. The history of the old Prometheus servers does not
move. CronJobs keep their label: `cronjob-stack/alerts=off` still silences one.

## What it cannot see

- **What needs a list from you:** databases, queues, certificates, backups and your own services. The
  [alerts guide](https://quench-works.com/docs/alerts/) names a stack for each.
- **Its own cluster going down.** Then no alert goes out: watch the cluster from outside as well.

## Access

The stack may list Pods, Deployments, StatefulSets, DaemonSets, CronJobs, Jobs, autoscalers, quotas, disruption budgets and
nodes in the whole cluster, and read the metrics of the kubelets and the API server. In the namespace `default` it may also
list EndpointSlices and Services, to find the API servers. It can read neither Secrets nor ConfigMaps, and it can change
nothing.
