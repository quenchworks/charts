# Glances

[Glances](https://nicolargo.github.io/glances/), cross-platform system monitoring: CPU, memory, disks, network,
sensors and processes, in a web UI and a REST API, with exporters (Prometheus, InfluxDB and more). The chart runs one
Glances per node. The image is built from the release wheel by QuenchWorks, CVE-gated, signed with cosign and pinned
by digest.

## Install

```sh
helm install glances oci://ghcr.io/quenchworks/charts/glances
kubectl port-forward ds/glances-glances 61208:61208
```

## Upgrading to Glances 5 (chart 1.1)

Glances 5 is a rewrite. Check these before you upgrade:

- **The REST API moved from `/api/4` to `/api/5`** and its answers have a new shape. Update every
  dashboard or script that reads it.
- **Password hashes must be made again** with `glances --set-password`.
- **Some options are gone:** `--disable-check-update`, `--plugins`, `--cached-time` and the SNMP
  options. Glances does not start if `extraArgs` still has one.
- **Config thresholds were renamed**, for example `[network] rx_careful` is now
  `bytes_recv_careful`, with a value between 0 and 1. An old name is ignored with a warning.
- **The old client mode is gone** (port 61209). A Glances 4 client cannot read a Glances 5 server.

## Values

| Key | Default | Meaning |
|---|---|---|
| `node.hostPID` | `true` | See the node's processes (otherwise only the pod's). |
| `node.hostSys` | `true` | Mount the node's `/sys` read-only (sensors, disks, interfaces). |
| `extraArgs` | `[]` | Extra `glances` arguments, e.g. `["--export", "prometheus"]`. |
| `networkPolicy.allowExternal` | `true` | `false` limits access to pods labelled `<fullname>-client=true`. |

`hostPID` and the hostPath mount break the restricted and baseline PodSecurity profiles: install it in a namespace that
allows privileged workloads. The web UI and the API have no authentication.
