# Quenchworks juicefs-csi-driver

The [JuiceFS CSI driver](https://github.com/juicedata/juicefs-csi-driver) 0.34.0 with the
[JuiceFS](https://github.com/juicedata/juicefs) Community Edition 1.4.2 client: ReadWriteMany volumes on a POSIX
file system that keeps data in object storage (S3 and compatible stores, GCS, Azure, local files...) and metadata
in Redis or Valkey, PostgreSQL, MySQL, TiKV or etcd. Built from source by QuenchWorks on Wolfi, CVE-gated,
cosign-signed and pinned by digest.

```sh
helm install juicefs oci://ghcr.io/quenchworks/charts/juicefs-csi-driver -n juicefs --create-namespace \
  --set storageClass.create=true \
  --set storageClass.backend.name=shared \
  --set storageClass.backend.metaurl=redis://valkey.db:6379/1 \
  --set storageClass.backend.storage=s3 \
  --set storageClass.backend.bucket=https://my-bucket.s3.eu-west-1.amazonaws.com \
  --set storageClass.backend.accessKey=... --set storageClass.backend.secretKey=...
```

The chart runs upstream's layout: a controller (provisioner and resizer sidecars) that creates a subdirectory per
claim, and a node DaemonSet that starts one mount pod per volume in the release namespace. One image runs all
three: the driver, and the CE client in every mount pod (`JUICEFS_CE_MOUNT_IMAGE`). The controller and node plugin
are privileged, as FUSE mounts with Bidirectional propagation must be.

Community edition only: upstream's image also downloads the proprietary JuiceFS Enterprise client, which this one
leaves out, and the client is built without `juicefs gateway` and `juicefs webdav` (their old MinIO fork pins
coredns and etcd releases with open CVEs). Mounting, formatting and every metadata engine are unchanged.

A volume that does not exist yet is formatted on first mount from `storage`, `bucket` and the keys; for an existing
volume `name` and `metaurl` are enough. Formatting creates the bucket with the region as its location,
which S3 servers refuse for `us-east-1`: there, create the bucket first. Keep the volume Secret yourself with `storageClass.existingSecret` (keys
`name`, `metaurl`, `storage`, `bucket`, `access-key`, `secret-key`).

## Values

| Key | Default | Notes |
|---|---|---|
| `storageClass.create` | `false` | StorageClass plus its volume Secret |
| `storageClass.backend.*` | | Volume name, metadata URL, storage type, bucket, keys |
| `storageClass.existingSecret` | `""` | Use your own volume Secret |
| `config` | `{enableNodeSelector: false}` | The driver's config.yaml (mountPodPatch and more) |
| `hostDir` | `/var/lib/juicefs` | Host directories for mount points and volume config |
| `kubeletDir` | `/var/lib/kubelet` | Change for k0s, microk8s and other non-default kubelets |

## Release gate

Every release installs the chart on kind with Valkey (metadata) and VersityGW (an S3 bucket) from their published
charts, provisions a ReadWriteMany claim, writes it from one nonroot pod and reads it back from another, and
checks that the mount pod runs this chart's image.
