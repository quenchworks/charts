# Quenchworks csi-driver-smb

The Kubernetes [CSI driver for SMB](https://github.com/kubernetes-csi/csi-driver-smb) 1.20.4
provisions PersistentVolumes as subdirectories of an SMB share you already run (Samba, a Windows
file server, Azure Files over SMB) and mounts them into pods. Claims can be `ReadWriteMany`. The
driver and its CSI sidecars are built from source by QuenchWorks on Wolfi, CVE-gated,
cosign-signed, and pinned by digest.

```sh
kubectl -n kube-system create secret generic smb-creds \
  --from-literal=username=USER --from-literal=password=PASS
helm install csi-smb oci://ghcr.io/quenchworks/charts/csi-driver-smb -n kube-system \
  --set storageClass.create=true \
  --set storageClass.source=//fileserver.example.internal/share \
  --set storageClass.secretName=smb-creds
```

The chart installs the `smb.csi.k8s.io` CSIDriver, a controller Deployment (provisioner and
resizer) and a node DaemonSet. Both run the driver privileged as root on the host network, as
upstream's manifests do: the controller signs in to the share to create and delete each volume's
subdirectory, and the node plugin mounts it with `mount.cifs` and bidirectional mount propagation.
Nodes need the kernel's CIFS client (`cifs.ko`).

The credentials stay in your Secret (keys `username`, `password`, optionally `domain`); the chart
only names it. SMB has no POSIX owners, so `mountOptions` decide who in the pod can write: the
default `uid=1001,gid=1001,dir_mode=0777,file_mode=0777` suits the catalog's nonroot images.

## Values

| Key | Default | Notes |
|---|---|---|
| `driverName` | `smb.csi.k8s.io` | CSIDriver and provisioner name; two installs need different names |
| `defaultOnDeletePolicy` | `""` | `delete`, `retain` or `archive` when the StorageClass sets no `onDelete` |
| `storageClass.create` | `false` | Create a StorageClass for one share |
| `storageClass.source` | `""` | `//server/share`; required with `create` |
| `storageClass.secretName` / `.secretNamespace` | `""` | Existing credentials Secret; required with `create`; namespace defaults to the release's |
| `storageClass.subDir` | `""` | Template such as `${pvc.metadata.namespace}/${pvc.metadata.name}`; empty uses the PV name |
| `storageClass.mountOptions` | see values | Owner, modes and caching of the mounted share |
| `controller.hostNetwork` / `node.hostNetwork` | `true` | |
| `kubeletDir` | `/var/lib/kubelet` | Change for k0s or microk8s |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind next to the catalog's samba image. A `ReadWriteMany`
claim binds, one nonroot pod writes and a second reads it back, the file is checked on the server,
the claim expands to 2Gi, and deleting the claim removes the subdirectory and the PV.
