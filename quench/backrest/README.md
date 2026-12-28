# Quenchworks backrest

Hardened [Backrest](https://github.com/garethgeorge/backrest) 1.15.1: a web UI and scheduler for restic. Plans
back up paths on a schedule to local, S3, SFTP, B2 or rclone repositories, prune and check them, and restore
snapshots from the browser. Built from source by QuenchWorks with restic 0.20 (the version Backrest pins),
CVE-gated, cosign-signed and pinned by digest.

```sh
helm install backrest oci://ghcr.io/quenchworks/charts/backrest
kubectl port-forward svc/backrest-backrest 9898:9898   # then open http://localhost:9898/
```

The chart runs one pod, nonroot on a read-only root filesystem, with config.json and the operation log on a
volume at `/data` and restic's cache in an emptyDir. Create the first user in the web UI right away: until then
anyone who reaches it can. Plans back up paths inside the pod, so mount what they should copy with
`extraVolumes` and `extraVolumeMounts`. Service links are off: a Service named `backrest` would otherwise set
`BACKREST_PORT` to a URL, which Backrest reads as its listen address.

## Values

| Key | Default | Notes |
|---|---|---|
| `persistence.size` | `4Gi` | config.json and the operation log |
| `persistence.existingClaim` | `""` | Use your own claim |
| `extraVolumes` / `extraVolumeMounts` | `[]` | The data plans back up, or a local repository |
| `ingress.enabled` | `false` | Terminate TLS here |
| `networkPolicy.enabled` | `true` | Limits ingress to 9898; egress stays open for remote repositories |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind, names the instance through the API, adds a restic repository on the
volume, saves a plan, runs it, lists its snapshot, and finds both again after the pod is replaced.
