# Quenchworks snapshot-controller

The Kubernetes [CSI snapshot controller](https://github.com/kubernetes-csi/external-snapshotter)
8.7.1 and the VolumeSnapshot CRDs. With them, any CSI driver that runs the csi-snapshotter sidecar
can snapshot a PersistentVolumeClaim and restore it into a new one. The controller is built from
source by QuenchWorks on Wolfi, CVE-gated, cosign-signed, pinned by digest, and runs as uid 1001.

```sh
helm install snapshot-controller oci://ghcr.io/quenchworks/charts/snapshot-controller -n kube-system
```

Install it once per cluster. The CRDs (`VolumeSnapshot`, `VolumeSnapshotClass`,
`VolumeSnapshotContent`) ship in `templates/` so they upgrade with the chart, and are kept on
uninstall because deleting them deletes every snapshot object. Set `crds.enabled=false` when the
distribution already installs them.

Drivers in the catalog that snapshot: [csi-driver-nfs](https://quench-works.com/charts/csi-driver-nfs/)
with `snapshotter.enabled=true` (a tarball of the subdirectory on the export), Longhorn and Ceph CSI.

## Values

| Key | Default | Notes |
|---|---|---|
| `replicas` | `2` | Leader election picks the active one; `1` turns it off |
| `crds.enabled` | `true` | Install the VolumeSnapshot CRDs |
| `crds.keep` | `true` | Keep the CRDs on uninstall |
| `groupSnapshots.enabled` | `false` | VolumeGroupSnapshot CRDs (beta) and the `CSIVolumeGroupSnapshot` feature gate |
| `httpPort` | `8080` | Metrics and `/healthz/leader-election` |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind with csi-driver-nfs (snapshotter on) and an in-cluster NFS
server: a claim is written, snapshotted until the VolumeSnapshot is ready, restored into a new
claim, and the restored claim holds the file.
