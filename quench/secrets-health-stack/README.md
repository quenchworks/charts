# Quenchworks secrets-health-stack

When a secret stops syncing, nothing breaks at first. The app keeps running with the old password, and fails days later when
that password is changed. This stack watches [External Secrets](https://github.com/external-secrets/external-secrets) and
[Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets) and tells you on the same day. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | reads what both controllers report about each secret |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install secrets-health oci://ghcr.io/quenchworks/charts/secrets-health-stack -n secrets-watch --create-namespace -f values.yaml
```

It finds both controllers by itself, in any namespace, and works with one of them alone. They may come from our charts or
from the official ones: it looks for Pods with the label `app.kubernetes.io/name` `external-secrets` or `sealed-secrets`
and a port with the name `metrics`.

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

## The alerts

| Alert | When |
|---|---|
| `SecretNotSynced` | an ExternalSecret or ClusterExternalSecret has failed for `alerts.failingMinutes` (10) minutes |
| `SecretStoreFails` | the same for a SecretStore or ClusterSecretStore: the provider does not answer or refuses the login |
| `PushSecretFails` | the same for a PushSecret or ClusterPushSecret. See the note below |
| `SealedSecretFails` | the same for a SealedSecret that cannot be opened |
| `SecretsControllerDown` | a controller that ran in the last day has not answered for 5 minutes |
| `NoSecretsController` | neither tool is in the cluster |

**A deleted PushSecret can keep its alert.** External Secrets 3.0.0 goes on reporting a PushSecret that failed when it was
deleted, until its controller restarts: `kubectl -n <namespace> rollout restart deployment <controller>`.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule or limit by itself, without a restart.

## What it cannot see

- **A secret that syncs but is wrong.** If the store holds an old password, the sync still works.
- **An app that did not restart.** A new value in a Secret reaches environment variables only after a restart. The
  [reloader](https://quench-works.com/charts/reloader/) chart does that.
- **A SealedSecret that fails, if the controller runs with `--metrics-omit-secret-labels`.** Then it reports no states.

## Access

The stack may list Pods in the cluster, to find the two controllers. It cannot read a Secret, and the metrics it reads hold
names, never values. If a NetworkPolicy protects a controller, allow the namespace of this stack on its metrics port.
