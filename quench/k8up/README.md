# K8up

[K8up](https://k8up.io) backs up Kubernetes PVCs with restic into S3-compatible storage. This chart
runs the operator on the QuenchWorks image. The backup, restore, check and prune pods it starts
run the same image, which carries restic from Wolfi. Both are nonroot, CVE-gated at build,
cosign-signed and pinned by digest.

## Install

```sh
helm install k8up oci://ghcr.io/quenchworks/charts/k8up -n k8up --create-namespace
```

The CRDs install from the chart's `crds/` directory on the first install. Helm does not upgrade
CRDs, so apply `crds/crds.yaml` from the new chart version before upgrading across K8up releases.

The operator watches all namespaces. Create a `Backup` or `Schedule` in the namespace whose PVCs
it should cover; the install notes show a complete example. Backup pods run as uid 1001: to read
PVCs owned by another uid, set `spec.podSecurityContext` on the resource.

The ClusterRole `k8up-executor` keeps upstream's fixed name, because the operator binds each backup
namespace's ServiceAccount to it by that name. Install one K8up per cluster.

## Values

| Key | Default | Description |
|---|---|---|
| `image.repository` | `ghcr.io/quenchworks/images/k8up` | Operator and backup pod image |
| `image.digest` | pinned | Rewritten on every image release |
| `replicaCount` | `1` | Leader election is always on; extras are standbys |
| `skipWithoutAnnotation` | `false` | Back up only PVCs annotated `k8up.io/backup=true` |
| `repositorySecretName` | `k8up-repo` | Per-namespace Secret with repository settings |
| `timezone` | `""` | `TZ` for Schedule cron expressions (UTC when empty) |
| `extraEnvVars` | `[]` | More operator settings, for example `BACKUP_GLOBALS3ENDPOINT` |
| `resources` | see values | Operator resources |
| `rbac.create` | `true` | ServiceAccount, the operator ClusterRole and `k8up-executor` |

## Not included

Upstream's Grafana dashboard and PrometheusRule templates. The operator serves metrics on the
`<release>-k8up-metrics` Service, port 8080.
