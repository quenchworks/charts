# Quenchworks volsync

[VolSync](https://github.com/backube/volsync) replicates and backs up PersistentVolumeClaims
asynchronously. A ReplicationSource takes a CSI snapshot or clone of a claim on a schedule and moves
it with one of five movers: rclone (to object storage), restic (deduplicated backups), rsync over ssh,
rsync-tls, or syncthing (live, two-way). A ReplicationDestination receives the data. The manager and
every mover run from one image, built from source by QuenchWorks on Wolfi, CVE-gated, cosign-signed
and pinned by digest.

**Install the VolumeSnapshot CRDs first**, also if you never take a snapshot. Without them the manager starts, then
exits after two minutes, again and again, and copies nothing. Our [snapshot-controller](../snapshot-controller) chart
brings them:

```sh
kubectl get crd volumesnapshots.snapshot.storage.k8s.io ||
  helm install snapshot-controller oci://ghcr.io/quenchworks/charts/snapshot-controller -n kube-system
helm install volsync oci://ghcr.io/quenchworks/charts/volsync -n volsync-system --create-namespace
```

Copies from a snapshot also need a CSI driver that can take one, for example our [csi-driver-nfs](../csi-driver-nfs)
chart.

The chart installs the ReplicationSource and ReplicationDestination CRDs (kept on uninstall), upstream's
RBAC and the manager, nonroot on a read-only root filesystem. Mover Jobs run in the namespaces of
the claims they copy; give them a `moverSecurityContext` matching the claim's owner, or annotate the
namespace `volsync.backube/privileged-movers: "true"` to let them run as root.

The movers' syncthing (manager and mover) is built without QUIC: quic-go's 0.52 line carries open
CVEs and its fixed lines break syncthing 1.30. Syncthing then uses TCP, which the mover's Service
exposes anyway.

## Values

| Key | Default | Notes |
|---|---|---|
| `crds.enabled` / `crds.keep` | `true` / `true` | Install the CRDs; keep them on uninstall |
| `replicas` | `1` | Leader election is always on |
| `logLevel` | `info` | `debug`, `info` or `error` |
| `imagePullSecrets` | `[]` | Also handed to every mover Job |
| `extraArgs` | `[]` | More manager flags |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind with the published snapshot-controller and csi-driver-nfs
charts and an in-cluster NFS server. A nonroot pod writes to claim `data`; an rsync-tls
ReplicationSource snapshots it and pushes it to a ReplicationDestination that writes claim `copy`;
a second nonroot pod reads the files back from `copy`.
