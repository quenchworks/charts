# Quenchworks csi-driver-nfs

The Kubernetes [CSI driver for NFS](https://github.com/kubernetes-csi/csi-driver-nfs) 4.13.6
provisions PersistentVolumes as subdirectories of an NFS export you already run, and mounts them
into pods. Claims can be `ReadWriteMany`. The driver and its CSI sidecars are built from source by
QuenchWorks on Wolfi, CVE-gated, cosign-signed, and pinned by digest.

```sh
helm install csi-nfs oci://ghcr.io/quenchworks/charts/csi-driver-nfs -n kube-system \
  --set storageClass.create=true \
  --set storageClass.server=nfs.example.internal \
  --set storageClass.share=/exports
```

The chart installs the `nfs.csi.k8s.io` CSIDriver, a controller Deployment (provisioner, resizer
and, with `snapshotter.enabled`, the snapshotter) and a node DaemonSet. Both run the driver
privileged as root on the host network, as upstream's manifests do: the controller mounts the
export to create and delete each volume's subdirectory, and the node plugin mounts volumes into
pods with bidirectional mount propagation. Nodes need the kernel's NFS client.

New subdirectories are owned by root with mode 0755 unless `mountPermissions` says otherwise; set
it to `"0777"` (or give pods `fsGroup` on an export that honours it) when pods run as a nonroot
user.

## Values

| Key | Default | Notes |
|---|---|---|
| `driverName` | `nfs.csi.k8s.io` | CSIDriver and provisioner name; two installs need different names |
| `mountPermissions` | `"0"` | Mode of new subdirectories, octal; `"0"` leaves root-owned 0755 |
| `defaultOnDeletePolicy` | `""` | `delete`, `retain` or `archive` when the StorageClass sets no `onDelete` |
| `snapshotter.enabled` | `false` | Needs the VolumeSnapshot CRDs and a snapshot controller, not installed here |
| `storageClass.create` | `false` | Create a StorageClass for one export |
| `storageClass.server` / `.share` | `""` | Required with `create` |
| `storageClass.subDir` | `""` | Template such as `${pvc.metadata.namespace}/${pvc.metadata.name}`; empty uses the PV name |
| `storageClass.mountOptions` | `[nfsvers=4.1]` | |
| `controller.hostNetwork` / `node.hostNetwork` | `true` | |
| `kubeletDir` | `/var/lib/kubelet` | Change for k0s or microk8s |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind next to Kubernetes' e2e NFS server. A `ReadWriteMany`
claim binds, one nonroot pod writes and a second reads it back, the file is checked on the server,
the claim expands to 2Gi, and deleting the claim removes the subdirectory and the PV.
