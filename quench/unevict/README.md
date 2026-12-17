# Quenchworks unevict

[unevict](https://github.com/quenchworks/unevict) finds pods the kubelet evicted for local ephemeral storage, or
is about to, names the check that tripped, reports them per workload, and raises the limit where you opt in.
QuenchWorks builds it from source onto a minimal, nonroot, CVE-gated image, cosign-signed and pinned by digest.

A pod with `limits.ephemeral-storage` or an `emptyDir.sizeLimit` is evicted, with no grace period, the moment
its write layer, logs or emptyDir volumes pass the limit. The kubelet already measures every byte it judges;
unevict reads those numbers through the API server and turns them into a per-workload answer with a suggested
limit. One Deployment, no node agent, no host mounts.

## Install

```bash
helm install unevict oci://ghcr.io/quenchworks/charts/unevict -n unevict-system --create-namespace
kubectl get storagereports -A
```

```
NAME                 KIND         WORKLOAD         EVICTIONS   USED   NODEPRESSURE   RECOMMENDATION             UPDATED
pod-over-container   Pod          over-container   1           150%                  raise container app, pod   1s
pod-over-emptydir    Pod          over-emptydir    1           150%                  raise emptyDir cache       1s
pod-steady           Pod          steady           0           50%                   within limits              1s
```

Let it fix a workload. The raise is 1.5 times the limit, or the peak plus 25%, whichever is more, capped at
`operator.max`; a request equal to the limit moves with it:

```bash
kubectl annotate deploy/api unevict.quench-works.com/raise=true
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/unevict:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `operator.interval` | `30s` | How often every node's kubelet stats are read |
| `operator.window` | `1h` | History a judgement uses |
| `operator.threshold` | `0.9` | Share of a limit a peak must reach to count as close to eviction; an eviction always counts |
| `operator.raiseFactor` | `1.5` | Multiplier per raise |
| `operator.headroom` | `0.25` | A raise also covers the peak plus this share |
| `operator.max` | `20Gi` | Cap on any raise; `unevict.quench-works.com/max` on a workload or Namespace sets its own |
| `operator.remediate` | `true` | Patch rights for opt-in raises; `false` reports and proposes only |
| `logLevel` | `info` | debug, info, warn or error |

## How it works

The operator lists pods and records each storage eviction with the check its message names: `emptyDir`
(the volume's `sizeLimit`), `pod` (the containers' summed limits, emptyDir volumes included) or `container`
(one container's write layer and logs). A node-pressure eviction is counted apart: the pod was within its limits
and there is nothing to raise. Usage comes from each node's `/stats/summary` through the API server's node proxy
(RBAC `nodes/proxy` get). The `StorageReport` CRD ships in `crds/`; Helm installs it once and leaves it on
upgrade and uninstall.

## Uninstall

```bash
helm uninstall unevict -n unevict-system
kubectl delete crd storagereports.unevict.quench-works.com   # also removes every StorageReport
```

## Notes

- Raising a limit changes the pod template, so the workload rolls once. Bare Pods and Jobs are reported only:
  ephemeral storage cannot change on a running pod.
- Without the opt-in annotation nothing changes; the StorageReport carries the patch it would apply in
  `status.proposedPatch`. `unevict.quench-works.com/restore=true` puts the first values back.
- unevict never lowers a value and never removes a limit.
