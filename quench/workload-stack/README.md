# Quenchworks workload-stack

Kubernetes restarts a broken Pod again and again, and tells nobody. This stack does: it watches the Pods, Deployments,
StatefulSets and DaemonSets of the whole cluster, sends an alert when one stays broken, and lists them on one dashboard
with the reason. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reports the state of every Pod and Deployment |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the broken ones |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install workloads oci://ghcr.io/quenchworks/charts/workload-stack -n workload-watch --create-namespace -f values.yaml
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

With `group_by: [namespace]` a broken namespace sends one message, not one for each Pod. E-mail, webhooks and the others
are in the [Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the
stack once per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `PodCrashLooping` | a container ends again and again |
| `ImagePullFailed` | the image does not exist, or the registry refuses it |
| `ContainerCannotStart` | often a Secret or ConfigMap that does not exist |
| `PodHasNoNode` | no node has room for the Pod, or none matches its rules |
| `OutOfMemory` | a container was killed because it reached its memory limit. At the first time, and for 15 minutes |
| `WorkloadNotReady` | a Deployment, StatefulSet or DaemonSet has had fewer ready Pods than wanted for `alerts.notReadyAfterMinutes` (15) |
| `WorkloadMonitoringDown` | kube-state-metrics gives no data, so no other alert can fire |

The first four wait for `alerts.brokenAfterMinutes` (5), so a Pod that recovers by itself stays quiet. If your rollouts
take longer than 15 minutes, raise `alerts.notReadyAfterMinutes`.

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

- **An app that runs but does not work,** unless its readiness probe fails. Give every app a readiness probe.
- **An app that was scaled to 0.** Nothing is missing then.
- **CronJobs that fail or do not start.** That is what
  [cronjob-stack](https://quench-works.com/charts/cronjob-stack/) is for.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list Pods, Deployments, StatefulSets and DaemonSets, and nothing else. It cannot read Secrets. A password
written directly into the environment of a Pod is part of that Pod, so the stack's ServiceAccount could read it there:
keep passwords in Secrets.
