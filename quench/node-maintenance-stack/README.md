# Quenchworks node-maintenance-stack

Looks after the nodes of a cluster. One install of three charts, each on a CVE-gated image:

| Step | Component | What it does |
|---|---|---|
| Find | [node-problem-detector](https://github.com/kubernetes/node-problem-detector) | reads the kernel log on every node and reports problems as node conditions and events |
| Reboot | [kured](https://github.com/kubereboot/kured) | when a node asks for a reboot: cordon, drain, reboot, uncordon, one node at a time |
| Rebalance | [descheduler](https://github.com/kubernetes-sigs/descheduler) | evicts badly placed pods, such as two replicas left on one node after a drain |

The three do not call each other. A problem that node-problem-detector reports does not start a reboot.

## Install

```sh
helm install nodes oci://ghcr.io/quenchworks/charts/node-maintenance-stack -n node-maintenance --create-namespace
```

If you already run one of the three, or `autoscaling-stack` (it includes descheduler), turn that part off here.

## Reboots

**kured reboots nodes.** It does so when `/var/run/reboot-required` exists on a node, a file that Debian and
Ubuntu write after some package updates. By default it may happen at any hour. Set a window before you use it in
production:

```yaml
kured:
  rebootDays: [sa, su]
  startTime: "2:00"
  endTime: "6:00"
  timeZone: UTC
```

A drain respects PodDisruptionBudgets, and waits for as long as one blocks it unless you set `kured.drainTimeout`.
kured runs privileged, because it starts the reboot in the host's own namespaces.

## Values

| Value | Default | Meaning |
|---|---|---|
| `node-problem-detector.enabled` | `true` | an agent on every node |
| `kured.enabled` | `true` | an agent on every node |
| `descheduler.enabled` | `true` | one Deployment |
| `<component>.*` | | every value of that component's own chart |

Each chart's README has the details:
[node-problem-detector](https://github.com/quenchworks/charts/tree/main/quench/node-problem-detector),
[kured](https://github.com/quenchworks/charts/tree/main/quench/kured),
[descheduler](https://github.com/quenchworks/charts/tree/main/quench/descheduler).

## Release gate

On a kind cluster with two workers, a line in a node's log becomes a node condition. Then one worker asks for a
reboot: kured drains it and runs the reboot command (which does nothing in the test), and both replicas of a test
Deployment end up on the other worker. After the uncordon, descheduler evicts one of them and it returns to the
first worker.
