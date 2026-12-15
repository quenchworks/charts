# node-problem-detector

[node-problem-detector](https://github.com/kubernetes/node-problem-detector) runs on every node and
turns what it finds in the kernel log, the journal and the system stats into Kubernetes objects:
permanent problems become NodeConditions (`KernelDeadlock`, `ReadonlyFilesystem`, ...), temporary
ones become Events (`OOMKilling`, `TaskHung`, `KernelOops`, ...). Remediation tools such as the
cluster autoscaler, Draino or your own controllers act on those conditions. The image is built from
source with journald support, CVE-gated at build, cosign-signed and pinned by digest.

## Install

```sh
helm install npd oci://ghcr.io/quenchworks/charts/node-problem-detector -n kube-system
```

The pod is privileged and runs as root, as upstream's: the kernel monitor reads `/dev/kmsg`,
which needs both. It mounts `/dev/kmsg` and `/var/log` read-only and tolerates every taint.

## Monitors

Upstream's kernel monitor and read-only-filesystem monitor always run. Add more of the monitors in
the image by path with `extraLogMonitors` (`/config/docker-monitor.json`,
`/config/systemd-monitor.json`, `/config/kernel-monitor-filelog.json`, ...).

Your own monitors go in `customMonitors`, file name to config. This one turns a line in a log file on
the node into a condition:

```yaml
customMonitors:
  app-monitor.json:
    plugin: filelog
    pluginConfig: { timestamp: "^.{15}", message: "(.*)", timestampFormat: "Jan _2 15:04:05" }
    logPath: /var/log/app.log
    lookback: 5m
    bufferSize: 10
    source: app-monitor
    conditions:
      - { type: AppProblem, reason: AppIsHealthy, message: "app is healthy" }
    rules:
      - { type: permanent, condition: AppProblem, reason: AppCrashed, pattern: "app crashed: .*" }
```

Log files must sit under `/var/log` on the node, the only host log path the pod mounts.

## Values

| Key | Default | Description |
|---|---|---|
| `image.repository` | `ghcr.io/quenchworks/images/node-problem-detector` | Image |
| `image.digest` | pinned | Rewritten on every image release |
| `extraLogMonitors` | `[]` | More of upstream's monitors, by path in the image |
| `customMonitors` | `{}` | Your monitors, mounted at `/custom-config/<name>` |
| `systemStatsMonitor` | `true` | Host CPU, disk, memory and network metrics |
| `heartbeatPeriod` | `5m0s` | How often conditions re-sync with the API server |
| `extraArgs` | `[]` | More node-problem-detector flags |
| `tolerations` | every taint | Where it runs |
| `priorityClassName` | `system-node-critical` | |
| `resources` | see values | |

## Metrics

The `<release>-metrics` Service serves Prometheus metrics on port 20257: `problem_counter` and
`problem_gauge` per reason, and the host metrics of the system-stats monitor.
