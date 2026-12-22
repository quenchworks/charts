# Quenchworks victoriametrics-operator

The [VictoriaMetrics Operator](https://github.com/VictoriaMetrics/operator) 0.76.0
on QuenchWorks images (built from source, nonroot, CVE-gated at build, pinned by
digest, cosign-signed). It runs VMSingle, VMCluster, VMAgent, VMAlert, VMAuth,
Alertmanager and VictoriaLogs from Kubernetes resources, and scrapes targets
described by VMServiceScrape, VMPodScrape or the Prometheus Operator's
ServiceMonitor and PodMonitor objects.

The chart installs the 27 `operator.victoriametrics.com` CRDs (upstream's
description-free bundle from the release tag, which keeps the Helm release under
its 1 MiB limit), the operator Deployment and upstream's RBAC.

## Install

```bash
helm install vm-operator oci://ghcr.io/quenchworks/charts/victoriametrics-operator -n monitoring --create-namespace
```

Then a VMSingle and an agent that writes every scrape into it:

```yaml
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMSingle
metadata: { name: main }
spec: { retentionPeriod: "1" }
---
apiVersion: operator.victoriametrics.com/v1beta1
kind: VMAgent
metadata: { name: main }
spec:
  selectAllByDefault: true
  remoteWrite: [{ url: "http://vmsingle-main:8429/api/v1/write" }]
```

## Values

| Key | Default | Notes |
|---|---|---|
| `configReloader.repository` / `.digest` | our image | `VM_CONFIG_RELOADER_IMAGE`, the sidecar in every pod the operator runs |
| `vmsingleImage` | our `victoriametrics` 1.159.0 | `VM_VMSINGLEDEFAULT_IMAGE` / `_VERSION`; `null` keeps upstream's default |
| `watchNamespaces` | `[]` | `WATCH_NAMESPACE`; empty watches every namespace |
| `logLevel` | `info` | `--zap-log-level` |
| `extraArgs` | `[]` | more operator flags, e.g. `--client.qps=100` |
| `replicaCount` | `1` | above 1 turns on `--leader-elect` |
| `rbac.create` | `true` | upstream's ClusterRole plus a leader-election Role |

## Upgrading to operator 0.76

Apply the CRDs first: `helm show crds oci://ghcr.io/quenchworks/charts/victoriametrics-operator | kubectl apply --server-side --force-conflicts -f -`.
0.76 watches the new `VMEstimator` kind from the start and needs its CRD even if you create none.

- `vmBackup.acceptEULA` is gone from VMSingle and VMCluster. Set `spec.license.acceptEULA`.
- VTAgent now writes OTLP over HTTP. Change each `spec.remoteWrite[].url` from `/insert/native` to
  `/insert/opentelemetry/v1/traces`, or it cannot write data.
- VMSingle resources without their own `spec.image` move to VictoriaMetrics 1.159.0.

## Notes

- VMAgent, VMAlert, VMAuth, VMCluster and VictoriaLogs keep upstream's
  `victoriametrics/*` images unless you set `spec.image` on them; QuenchWorks
  publishes single-node `victoriametrics` and `victorialogs` today.
- Helm installs the CRDs on first install and never upgrades or deletes them.
  Apply the new `crds/crds.yaml` yourself before upgrading across operator
  releases.
- The validating webhook is off (upstream's default without cert wiring).
