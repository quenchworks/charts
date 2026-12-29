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
volume at `/data` and restic's cache in an emptyDir. The chart writes the first user, `admin`, before the
first start; Backrest on its own has no sign-in until somebody adds a user. Plans back up paths inside the pod, so mount what they should copy with
`extraVolumes` and `extraVolumeMounts`. Service links are off: a Service named `backrest` would otherwise set
`BACKREST_PORT` to a URL, which Backrest reads as its listen address.

## Sign in

```sh
kubectl get secret backrest-backrest -o jsonpath='{.data.password}' | base64 -d
```

An installation from before chart 1.1 that has saved settings is not changed. If it has no user yet, its web UI is open to everybody who
reaches it: add one under Settings.

## Values

| Key | Default | Notes |
|---|---|---|
| `auth.username` / `auth.password` | `admin` / generated | The first user; used only while there is no config.json |
| `auth.existingSecret` | `""` | A Secret with a bcrypt hash under `password-bcrypt` instead |
| `persistence.size` | `4Gi` | config.json and the operation log |
| `persistence.existingClaim` | `""` | Use your own claim |
| `extraVolumes` / `extraVolumeMounts` | `[]` | The data plans back up, or a local repository |
| `ingress.enabled` | `false` | Terminate TLS here |
| `networkPolicy.enabled` | `true` | Limits ingress to 9898; egress stays open for remote repositories |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind, names the instance through the API, adds a restic repository on the
volume, saves a plan, runs it, lists its snapshot, and finds both again after the pod is replaced.
