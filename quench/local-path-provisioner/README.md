# local-path-provisioner

[local-path-provisioner](https://github.com/rancher/local-path-provisioner) gives Kubernetes dynamic
PersistentVolumes on each node's local disk: a claim against its StorageClass becomes a directory
under a node path, on the node where the first pod using it is scheduled. It is the default storage
of k3s and kind. Data does not move between nodes, so it fits single-node clusters, caches and
workloads that replicate on their own.

The provisioner runs nonroot on a read-only filesystem with no host mounts. For each volume it
starts a short-lived helper pod (our busybox image, pinned by digest) that creates or removes the
directory on the node, as root at the container level only.

## Install

```sh
helm install local-path oci://ghcr.io/quenchworks/charts/local-path-provisioner \
  -n local-path-storage --create-namespace
```

Then claim from the `local-path` StorageClass, or set `storageClass.defaultClass=true` to make it
the cluster default.

## Paths per node

```yaml
nodePathMap:
  - node: DEFAULT_PATH_FOR_NON_LISTED_NODES
    paths: ["/opt/local-path-provisioner"]
  - node: storage-1
    paths: ["/mnt/ssd", "/mnt/hdd"]
  - node: control-plane-1
    paths: []
```

A node with several paths gets volumes spread across them; a node listed with no paths gets none.
`storageClass.pathPattern` sets the directory name, for example
`"{{ .PVC.Namespace }}/{{ .PVC.Name }}/"`. The rendered path must start with `<namespace>/<pvc>/`, or the
provisioner refuses the claim.

## Switching from upstream

`provisionerName` stays `rancher.io/local-path`, so PVs an upstream install made are still deleted
and cleaned up by this one. Uninstall upstream first: two provisioners with one name race for every
claim. To run next to another install, such as the one kind ships, give this one its own
`provisionerName` and `storageClass.name`.

## Values

| Key | Default | Description |
|---|---|---|
| `image.digest` | pinned | Rewritten on every image release |
| `helperImage.repository` / `.digest` | busybox, pinned | Runs the setup and teardown scripts |
| `provisionerName` | `rancher.io/local-path` | Name recorded on PVs |
| `nodePathMap` | `/opt/local-path-provisioner` on every node | Where volumes live |
| `storageClass.create` | `true` | |
| `storageClass.name` | `local-path` | |
| `storageClass.defaultClass` | `false` | Mark it the cluster default |
| `storageClass.reclaimPolicy` | `Delete` | `Retain` keeps the directory after the claim goes |
| `storageClass.volumeBindingMode` | `WaitForFirstConsumer` | |
| `storageClass.pathPattern` | upstream's | Directory under the node path |
| `extraArgs` | `[]` | More `start` flags, e.g. `--worker-threads=8` |
