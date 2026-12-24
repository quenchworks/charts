# Quenchworks victoria-stack

Metrics and logs for a Kubernetes cluster, stored in VictoriaMetrics and VictoriaLogs. One install, no operator and no
CRDs, each component on a CVE-gated image:

| Component | What it does |
|---|---|
| [VictoriaMetrics](https://github.com/VictoriaMetrics/VictoriaMetrics) | scrapes the cluster and stores the metrics |
| [VictoriaLogs](https://github.com/VictoriaMetrics/VictoriaLogs) | stores the logs, with its own search page |
| [Vector](https://github.com/vectordotdev/vector) | reads every pod's log on every node and sends it to VictoriaLogs |
| [Grafana](https://github.com/grafana/grafana) | four dashboards for the metrics |
| kube-state-metrics, node-exporter | metrics about Kubernetes objects and nodes |

Need traces or Loki? See [lgtm-stack](https://github.com/quenchworks/charts/tree/main/quench/lgtm-stack).

## Install

```sh
helm install monitoring oci://ghcr.io/quenchworks/charts/victoria-stack -n monitoring --create-namespace
```

**Metrics:** open Grafana. The user is `admin`.

```sh
kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d
kubectl -n monitoring port-forward svc/monitoring-grafana 3000
```

**Logs:** open <http://127.0.0.1:9428/select/vmui> and search, for example `error namespace:"shop"`.

```sh
kubectl -n monitoring port-forward svc/monitoring-victorialogs 9428
```

Logs are not in Grafana: that needs the VictoriaLogs plugin, which the Grafana image does not contain.

**Your own metrics:** annotate the pod, and VictoriaMetrics scrapes it.

```yaml
prometheus.io/scrape: "true"
prometheus.io/port: "8080"
prometheus.io/path: /metrics   # the default
```

## Before you use it

- **VictoriaLogs has no login.** Anyone who can reach it can read every pod's log. A NetworkPolicy lets only pods in the
  release namespace connect, and it needs a network plugin that enforces it. Do not expose port 9428 without a proxy
  that checks who is asking.
- **Vector runs as root** and mounts the node's log directories read-only, because container logs belong to root.
  node-exporter uses the host's process and network namespaces. Turn them off with `vector.enabled=false` and
  `nodeExporter.enabled=false`.
- **A new Vector pod reads the node's log files from the start again**, so lines that are still on the node appear
  twice in VictoriaLogs.
- Some names are fixed: install the stack once per namespace.

## Values

| Value | Default | Meaning |
|---|---|---|
| `victoriametrics.config.retentionPeriod` | `"1"` | how long to keep metrics, in months |
| `victoriametrics.persistence.size` | `8Gi` | the volume for metrics |
| `victorialogs.args` | `[-retentionPeriod=30d]` | how long to keep logs |
| `victorialogs.persistence.size` | `10Gi` | the volume for logs |
| `grafana.persistence.enabled` | `false` | keep dashboards that you make yourself |
| `dashboards.include.*` | `true` | the bundled dashboards |
| `vector.enabled`, `kubeStateMetrics.enabled`, `nodeExporter.enabled` | `true` | the collectors |
| `ingress.enabled` | `false` | an Ingress for Grafana |
| `victoriametrics.*`, `victorialogs.*`, `grafana.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, a pod writes a line. The line must be in VictoriaLogs under the pod's name, with the time it was
written, and still be there after VictoriaLogs restarts. Grafana must find node, Kubernetes object and container
metrics through its data source and list the four dashboards.

## Upgrading to 1.1

VictoriaMetrics no longer has the right to `nodes/proxy`, which also allowed it to run commands in every Pod. It reads the
kubelet and cAdvisor from each node directly, on port 10250.
The `instance` label of these metrics is now the name of the node instead of `kubernetes.default.svc:443`.
