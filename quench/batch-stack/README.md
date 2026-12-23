# Quenchworks batch-stack

A shared queue for heavy work. Each team gets a quota of CPU, memory and GPUs. What does not fit waits, and starts by itself
when there is room. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Kueue](https://github.com/kubernetes-sigs/kueue) | holds work until its team has quota |
| [KubeRay](https://github.com/ray-project/kuberay) | runs Ray clusters and Ray jobs |
| [Kubeflow Trainer](https://github.com/kubeflow/trainer) | runs training jobs on several nodes, with JobSet |

## Install

```yaml
# values.yaml
teams:
  - name: research
    namespace: research
    quota: { cpu: 16, memory: 64Gi, nvidia.com/gpu: 2 }
  - name: reports
    namespace: reports
    quota: { cpu: 8, memory: 32Gi, nvidia.com/gpu: 0 }
```

```sh
kubectl create namespace research
kubectl create namespace reports
helm install batch oci://ghcr.io/quenchworks/charts/batch-stack -n batch-system --create-namespace -f values.yaml
```

Every Job, Ray cluster and training job in those namespaces now goes through the queue of its team. Nobody has to add a label.

```sh
kubectl get workloads -A        # what waits, what runs
kubectl get clusterqueues
```

## Borrowing

A team can use quota that the others leave unused, so the cluster does not stand idle. Limit it with `borrow`, for example
`borrow: { nvidia.com/gpu: 1 }`, or stop it with `0`.

**Borrowed quota can be taken back in the middle of a run.** When the owner needs it, Kueue stops work of the borrower and
queues it again, and a Job then starts from the beginning. Save checkpoints in long work, or set `reclaim: false`: the owner
then waits until the borrower's work ends.

## Good to know

- **Kueue counts requests, not real use.** A pod without `resources.requests` takes nothing from the quota. Set a
  `LimitRange` in each namespace of a team to give pods a default.
- **Work that asks for a resource which the quota does not name never starts.** Name every resource, with `0` if the team has
  none of its own and only borrows.
- The sum of all quotas should fit the cluster. Kueue does not check it, and work that it admits can still wait for a node.
- Work that already runs when you add a team is not stopped, and does not count.
- Namespaces without a team are left alone. To hold their Jobs too, set `kueue.config.manageJobsWithoutQueueName: true`.
  **That setting also stops Jobs that already run without a queue**, and they wait until their namespace gets one. Set it
  before there is such work, or when none is running.
- **Taking a team out of `teams` does not delete its queue.** Delete it yourself, or its work goes on through it:
  `kubectl -n <namespace> delete localqueue default` and `kubectl delete clusterqueue <team>`.
- For different kinds of nodes, such as two GPU models, write your own `ResourceFlavor` and `ClusterQueue`. The chart makes one
  flavor for all nodes.
- The controllers ask for 1.1 CPUs together. A new value under `kueue.config` starts a second Kueue pod before the first one
  stops, so keep another 0.5 CPU free on a node, or the upgrade waits until it times out.
- Install it once per cluster. If one of the three is already there, do not install it a second time.
- Helm installs the CRDs with the first install and never upgrades them. Apply those of the component charts before you move
  to a new version of them.

## Values

| Value | Default | Meaning |
|---|---|---|
| `teams` | none | `name`, `namespace`, `quota`, and optionally `borrow` |
| `reclaim` | `true` | take lent quota back by stopping the borrower's work |
| `kueue.config` | | controller settings of Kueue |
| `kuberay.enabled`, `kubeflow-trainer.enabled` | `true` | leave one out |
| `kueue.*`, `kuberay.*`, `kubeflow-trainer.*` | | every value of that component's own chart |

## Release gate

On a kind cluster with two teams of 1 CPU each: a Job without a label has to go through its team's queue, borrow the other
team's CPU and wait when nothing is left, and the lender has to get its CPU back. A Ray cluster and a training job have to wait
and then start. Work without a queue has to be left alone, and held after the setting above. An upgrade has to bring a new
quota and a new team without stopping running work. The test uses no GPU, and the Ray cluster's pod does not run Ray itself.
