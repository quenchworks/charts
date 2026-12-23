# Quenchworks limits-stack

Finds the containers that their own resource limits hurt, and fixes them where you opt in. One install of
three QuenchWorks tools, each built from source onto a CVE-gated image:

| Limit | What goes wrong | Tool | Report |
|---|---|---|---|
| CPU | the container is throttled and slows down | [unthrottle](https://github.com/quenchworks/unthrottle) | `ThrottleReport` |
| Memory | the container is OOM killed | [unoom](https://github.com/quenchworks/unoom) | `MemoryReport` |
| Ephemeral storage | the pod is evicted | [unevict](https://github.com/quenchworks/unevict) | `StorageReport` |

## Install

```sh
helm install limits oci://ghcr.io/quenchworks/charts/limits-stack -n limits-system --create-namespace
kubectl get throttlereports,memoryreports,storagereports -A
```

If you already run one of the three charts, or `autoscaling-stack` or `observability-stack` (both include
unthrottle and unoom), turn that tool off here. Two copies would report on, and patch, the same workloads.

## Let it fix a workload

The tools only report until you annotate a workload:

```sh
kubectl annotate deploy/api unthrottle.quench-works.com/remove-cpu-limit=true
kubectl annotate deploy/api unoom.quench-works.com/raise-memory-limit=true
kubectl annotate deploy/api unevict.quench-works.com/raise=true
```

A fix changes the pod template, so the workload rolls out again. To rule fixes out for the whole cluster,
set `operator.remediate=false` for each tool: the operators then have no right to patch workloads.

## Values

| Value | Default | Meaning |
|---|---|---|
| `unthrottle.enabled` | `true` | CPU limits; an agent on every node and an operator |
| `unoom.enabled` | `true` | memory limits; an agent on every node and an operator |
| `unevict.enabled` | `true` | ephemeral-storage limits; an operator only |
| `<tool>.*` | | every value of that tool's own chart |

The agents read cgroup files from the node through a read-only host mount. Each chart's README has the details:
[unthrottle](https://github.com/quenchworks/charts/tree/main/quench/unthrottle),
[unoom](https://github.com/quenchworks/charts/tree/main/quench/unoom),
[unevict](https://github.com/quenchworks/charts/tree/main/quench/unevict).

The report CRDs come from the three charts. Helm installs them once, does not update them on `helm upgrade`
and leaves them in place on uninstall.

## Release gate

One Deployment per limit runs into it on a kind cluster: one burns CPU, one is OOM killed, one is evicted. The
gate passes when unthrottle has removed the CPU limit and unoom and unevict have raised theirs.
