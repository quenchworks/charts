# Quenchworks unoom

[unoom](https://github.com/quenchworks/unoom) finds containers that their memory limit is killing, or is about
to, reports them per workload, and raises the limit where you opt in. QuenchWorks builds it from source onto a
minimal, nonroot, CVE-gated image, cosign-signed and pinned by digest.

A container that reaches `limits.memory` is ended by the OOM killer, the pod restarts, and the next spike does
it again. The kernel counts the kills, the peak and every time the limit was hit; unoom reads them and turns
them into a per-workload answer with a suggested limit.

## Install

```bash
helm install unoom oci://ghcr.io/quenchworks/charts/unoom -n unoom-system --create-namespace
kubectl get memoryreports -A
```

```
NAMESPACE   NAME              KIND         OOMKILLS   USED   RECOMMENDATION
shop        deployment-leak   Deployment   3          100%   raise limits.memory: leak
```

Let it fix a workload. Only containers short of memory are raised, to the larger of 1.5 times the limit or the
peak plus 25%; a request equal to the limit moves with it:

```bash
kubectl annotate deploy/leak unoom.quench-works.com/raise-memory-limit=true
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/unoom:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `operator.replicas` | `1` | Above 1, replicas elect a leader through a Lease |
| `operator.window` | `1h` | History a judgement uses |
| `operator.threshold` | `0.9` | Peak working set over the limit that counts as hurting; any OOM kill always does |
| `operator.raiseFactor` | `1.5` | Multiplier for `limits.memory` on opted-in workloads |
| `operator.headroom` | `0.25` | The raise is at least the peak plus this share |
| `operator.remediate` | `true` | Patch rights for opt-in raises; `false` is report only |
| `operator.admissionWarning` | `false` | Warn (never deny) on applies that set a limit below a measured peak or at an OOM-killed one |
| `operator.namespaces` / `operator.excludeNamespaces` | `[]` | Namespace filter |
| `operator.namespaceSelector` | `""` | Only watch namespaces whose labels match |
| `operator.alertmanagerURL` | `""` | Post `MemoryLimitOOMKilled` and `MemoryLimitNear` alerts to this Alertmanager |
| `otlpEndpoint` | `""` | Push metrics over OTLP/HTTP to a collector |
| `scrapeAnnotations` | `true` | `prometheus.io/scrape` on both pods |
| `serviceMonitor.enabled` | `false` | ServiceMonitor (Prometheus Operator CRDs) |
| `prometheusRule.enabled` | `false` | `MemoryLimitOOMKilled`, `MemoryLimitNear`, `UnoomAgentMissing` and `UnoomOperatorDown` rules |
| `grafanaDashboard.enabled` | `false` | Dashboard ConfigMap for the Grafana sidecar (`grafana_dashboard: "1"`) |
| `agent.cgroupRoot` | `/sys/fs/cgroup` | cgroup mount on the node (v2, or the v1 hierarchy root) |

## Architecture

- **agent**, a DaemonSet on every Linux node. It mounts the node's cgroup tree read-only, keeps a watch cache of
  the node's pods, and serves `/metrics` and `/report` on 9820. No privilege, no host network.
- **operator**, a Deployment. It collects every agent's report in parallel, keeps a sliding window per workload,
  writes `MemoryReport` objects, records `OOMKilled`, `MemoryAtLimit` and `MemoryLimitRaised` Events, and serves
  `/metrics` on 9821.

The ports differ from unthrottle's (9810/9811), so both run on the same nodes. The `MemoryReport` CRD ships in
`crds/`; Helm installs it once and leaves it on upgrade and uninstall.

## Uninstall

```bash
helm uninstall unoom -n unoom-system
kubectl delete crd memoryreports.unoom.quench-works.com   # also removes every MemoryReport
```

## Notes

- cgroup v2 and v1 nodes both work; `memory.peak` needs kernel 5.19+, PSI is v2 only.
- Raising a limit changes the pod template, so the workload rolls once. Bare pods and Job pods are resized in
  place on Kubernetes 1.33+.
- Without the opt-in annotation nothing changes; the MemoryReport carries the patch it would apply in
  `status.proposedPatch`. `unoom.quench-works.com/restore=true` puts the first limit back.
- unoom never removes a memory limit, and leaves workloads under a VerticalPodAutoscaler (any mode but `Off`
  or `Initial`) alone.
