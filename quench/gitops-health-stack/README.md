# Quenchworks gitops-health-stack

With GitOps, a merged change is supposed to reach the cluster by itself. When it does not, nothing breaks: the old version
simply keeps running, and nobody notices. This stack reads what Argo CD, Flux and External Secrets report about their own
objects, tells you when a change is stuck, and shows everything on one dashboard. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) | reads the state of the objects and controllers |
| [Prometheus](https://github.com/prometheus/prometheus) | finds what is stuck |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install gitops-watch oci://ghcr.io/quenchworks/charts/gitops-health-stack -n gitops-watch --create-namespace -f values.yaml
```

There is nothing to list: it finds the tools by itself, in every namespace, from our charts or from upstream's.

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [tool, alertname]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#deploys"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `ChangeNotDeployed` | a Flux Kustomization or HelmRelease is not ready, or an Argo CD Application stays out of sync although it syncs by itself, or its last sync failed |
| `SourceNotRead` | a Git repository, registry or bucket cannot be read, or Argo CD cannot render the manifests |
| `AppUnhealthy` | Argo CD calls an Application Degraded |
| `SecretNotUpdated` | an ExternalSecret or PushSecret is not ready |
| `SecretStoreNotReached` | a SecretStore or ClusterSecretStore is not ready |
| `ControllerDown` | a controller of one of the tools has had no ready Pod for 5 minutes |
| `LeftSuspended` | a Flux object has been suspended for 24 hours (`alerts.suspendedAfterHours`) |
| `NothingIsWatched` | there is no object of these tools in the cluster |
| `GitOpsMonitoringDown` | kube-state-metrics gives no data, so no other alert can fire |

The first five wait 15 minutes (`alerts.afterMinutes`), so a normal rollout stays quiet.

`SourceNotRead` is the one that is easy to miss: Flux goes on calling everything else ready, because the last version that
it read is deployed. An expired token can hide that way for weeks.

Prometheus picks up a changed limit or rule by itself, without a restart. Add your own rules under `ruleGroups`.

## What it does not tell you

- **An Argo CD Application without automatic sync may stay out of sync.** Somebody has to press the button, so only a
  failed sync raises an alert.
- **The reason.** The alert names the object, and its status has the message:
  `kubectl describe kustomization -n flux-system apps`.
- **Controllers with other names.** `ControllerDown` knows the names that our charts and upstream use. With
  `fullnameOverride` in the tool's own chart, add a rule of your own.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list the objects in the table above, Deployments and StatefulSets, and the names of the installed resource
types, and nothing else. It sees which ExternalSecrets exist, but it cannot read a Secret.
