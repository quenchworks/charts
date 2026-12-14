# Quenchworks unthrottle

[unthrottle](https://github.com/quenchworks/unthrottle) finds containers that their CPU limit is slowing down,
reports them per workload, and removes the limit where you opt in. QuenchWorks builds it from source onto a
minimal, nonroot, CVE-gated image, cosign-signed and pinned by digest.

A container with `limits.cpu` gets a CFS quota: once it spends its share of a 100 ms period it is paused until
the next one, even on an idle node. The kernel counts those pauses; unthrottle reads them and turns them into a
per-workload answer.

## Install

```bash
helm install unthrottle oci://ghcr.io/quenchworks/charts/unthrottle -n unthrottle-system --create-namespace
kubectl get throttlereports -A
```

```
NAMESPACE   NAME             KIND         WORKLOAD   THROTTLED   RECOMMENDATION
shop        deployment-api   Deployment   api        38%         remove limits.cpu, keep requests.cpu: api
```

Let it fix a workload. Only throttled containers lose `limits.cpu`; a container without a request gets
`requests.cpu` set to its old limit:

```bash
kubectl annotate deploy/api unthrottle.quench-works.com/remove-cpu-limit=true
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/unthrottle:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `operator.replicas` | `1` | Above 1, replicas elect a leader through a Lease |
| `operator.window` | `10m` | History a judgement uses |
| `operator.threshold` | `0.05` | Share of runnable CFS periods throttled that counts as hurting |
| `operator.minPeriods` | `300` | Runnable periods (100 ms each) needed before judging or acting |
| `operator.remediate` | `true` | Patch rights for opt-in removal; `false` is report only |
| `operator.raiseFactor` | `1.5` | Multiplier for `limits.cpu` on workloads annotated `raise-cpu-limit: "true"` |
| `operator.admissionWarning` | `false` | Warn (never deny) on applies that keep a CPU limit the workload's ThrottleReport measured throttled |
| `operator.namespaces` / `operator.excludeNamespaces` | `[]` | Namespace filter |
| `operator.namespaceSelector` | `""` | Only watch namespaces whose labels match |
| `operator.alertmanagerURL` | `""` | Post `CPULimitThrottling` alerts to this Alertmanager |
| `otlpEndpoint` | `""` | Push metrics over OTLP/HTTP to a collector |
| `scrapeAnnotations` | `true` | `prometheus.io/scrape` on both pods |
| `serviceMonitor.enabled` | `false` | ServiceMonitor (Prometheus Operator CRDs) |
| `prometheusRule.enabled` | `false` | `CPULimitThrottling` and `UnthrottleAgentMissing` rules |
| `grafanaDashboard.enabled` | `false` | Dashboard ConfigMap for the Grafana sidecar (`grafana_dashboard: "1"`) |
| `agent.cgroupRoot` | `/sys/fs/cgroup` | cgroup mount on the node (v2, or the v1 hierarchy root) |
| `agent.interval` / `operator.interval` | `10s` / `30s` | Sampling and reconcile periods |

## Architecture

- **agent**, a DaemonSet on every Linux node. It mounts the node's cgroup tree (v2, or v1's `cpu,cpuacct` controller) read-only, keeps a watch cache
  of the node's pods, and serves `/metrics` and `/report` on 9810. No privilege, no host network.
- **operator**, a one-replica Deployment. It collects every agent's report in parallel, keeps a sliding window
  per workload, writes `ThrottleReport` objects, records `CPUThrottled` and `CPULimitRemoved` Events, and
  serves `/metrics` on 9811.

The `ThrottleReport` CRD ships in `crds/`; Helm installs it once and leaves it on upgrade and uninstall.

## Configuration examples

Wire it into an existing monitoring stack:

```yaml
operator:
  alertmanagerURL: http://alertmanager.monitoring:9093
otlpEndpoint: http://otel-collector.observability:4318
serviceMonitor:
  enabled: true
prometheusRule:
  enabled: true
```

Report only, and only for two namespaces:

```yaml
operator:
  remediate: false
  namespaces: [shop, payments]
```

## Uninstall

```bash
helm uninstall unthrottle -n unthrottle-system
kubectl delete crd throttlereports.unthrottle.quench-works.com   # also removes every ThrottleReport
```

## Notes

- cgroup v2 nodes (Ubuntu 21.10+, Debian 11+, RHEL 9+, Amazon Linux 2023, Bottlerocket, Talos, GKE COS, AKS)
  and cgroup v1 nodes (Amazon Linux 2, unconverted RHEL 8) both work; PSI is v2 only. Both components default
  to `kubernetes.io/os: linux`.
- Removing a limit changes the pod template, so the workload rolls once.
- Without the opt-in annotation nothing changes; the ThrottleReport carries the patch it would apply in
  `status.proposedPatch`. `unthrottle.quench-works.com/restore=true` puts a removed limit back.
- Workloads under a VerticalPodAutoscaler (any mode but `Off` or `Initial`) and Guaranteed pods with whole-core
  CPU limits are left alone even when annotated.
