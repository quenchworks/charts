# Quenchworks longhorn

[Longhorn](https://longhorn.io) 1.13.1: replicated block storage for Kubernetes, with snapshots,
backups to S3 or NFS, and `ReadWriteMany` volumes over NFSv4. All 13 images are built from source by
QuenchWorks on Wolfi, CVE-gated, cosign-signed, and pinned by digest.

```sh
helm install longhorn oci://ghcr.io/quenchworks/charts/longhorn -n longhorn-system --create-namespace
```

On a cluster with fewer than three nodes, add `--set storageClass.replicas=1` (or 2).

## Before you install

- **Every node needs open-iscsi** with `iscsid` running and the `iscsi_tcp` module. `ReadWriteMany`
  volumes also need an NFSv4 client. kind cannot run Longhorn volumes: the iSCSI login needs the
  host's own network namespace.
- **longhorn-manager runs privileged as root**, like upstream, because it handles block devices and
  mounts on the node. The namespace must allow privileged pods.
- **One install per cluster.** Resource names are fixed; Longhorn looks some of them up by name.
- **V1 data engine only.** The instance-manager image has no SPDK, so leave the V2 engine off.
- **The UI has no login.** It is a ClusterIP Service; use `kubectl port-forward` or put an
  authenticating proxy in front of it.

## Values

| Key | Default | Notes |
|---|---|---|
| `defaultSettings` | `priority-class` | Any [Longhorn setting](https://longhorn.io/docs/1.13.1/references/settings/) by its own name, e.g. `default-data-path` |
| `backupTarget.url` / `.credentialSecret` | `""` | `s3://bucket@region/` or `nfs://server:/path` |
| `storageClass.replicas` | `3` | Copies of each volume, on different nodes |
| `storageClass.defaultClass` | `false` | Make `longhorn` the cluster default |
| `storageClass.parameters` | `{}` | Extra parameters, e.g. `nfsOptions` |
| `networkPolicy.enabled` | `true` | Upstream's ingress rules for the manager, engines and webhook |
| `networkPolicy.nodeCIDRs` | `[]` | Node ranges to allow on the iSCSI port (3260), for a CNI that filters traffic from the node itself |
| `networkPolicy.metricsFrom` | `[]` | NetworkPolicy peers that may scrape the manager; Prometheus needs an entry here |
| `csi.kubeletDir` | `""` | Set it if Longhorn cannot detect the kubelet's root directory |
| `metrics.serviceMonitor.enabled` | `false` | Needs the Prometheus Operator CRDs |
| `image.tag` | | Run your own image: set the tag and an empty `digest` |

## Upgrading

`helm upgrade` runs Longhorn's own pre-upgrade check, which refuses version jumps it does not support.

Volumes in use keep their current engine. When a chart release rebuilds an image without changing the
Longhorn version, Longhorn cannot swap the engine of an attached volume: it does so after the volume
detaches. Set `concurrent-automatic-engine-upgrade-per-node-limit` above 0 in `defaultSettings` to
have Longhorn move volumes to the new engine by itself, or upgrade them from the UI. Until then the
old engine image keeps running next to the new one.

## Uninstalling

`helm uninstall` deletes every Longhorn volume and its data. It fails until you allow it:

```sh
kubectl -n longhorn-system patch settings.longhorn.io deleting-confirmation-flag --type merge -p '{"value":"true"}'
```

## Release gate

Every release installs the chart on k3s, on a VM with open-iscsi. Nonroot pods write 64 MiB to a
`ReadWriteOnce` and a `ReadWriteMany` volume, and a second pod reads the same checksum after the
volume re-attaches. The gate then grows a volume in use, checks that an unrelated pod cannot reach the
manager, generates a support bundle, upgrades the release and uninstalls it.
