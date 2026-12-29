# Quenchworks undrain

[undrain](https://github.com/quenchworks/undrain) finds what would block a Kubernetes node drain, says why, reports it
per PodDisruptionBudget, and, where you opt in, stops broken pods from holding a node. QuenchWorks builds it from source
onto a minimal, nonroot, CVE-gated image, cosign-signed and pinned by digest.

`kubectl drain` gives one message for a budget that waits for a pod to recover and for a budget that can never be met,
and tries again without end. undrain tells them apart before anybody drains. One Deployment, no node agent, and no right
to evict.

## Install

```bash
helm install undrain oci://ghcr.io/quenchworks/charts/undrain -n undrain-system --create-namespace
kubectl get drainreports -A
```

`undrain check` gives the same answer with nothing installed:

```
NODE    NAMESPACE  POD                       BUDGET     CAUSE           SINCE  ADVICE
node-a  shop       bare                      -          no controller   -      nothing recreates it: kubectl drain needs --force and deletes it for good
node-a  shop       single-74c787bc56-4rg2v   single     never allows    94s    it covers one pod and never lets it go: run two, or set maxUnavailable to 1 and accept a short stop
node-a  shop       twice-74976467d8-56wsr    twice,web  two budgets     -      Kubernetes evicts no pod with two budgets: keep one of twice, web
node-a  shop       watcher-84fd8cb58c-mfsgf  watcher    unhealthy pods  94s    0 of 2 pods are ready and 1 must stay: look at watcher-84fd8cb58c-mfsgf and 1 more; unhealthyPodEvictionPolicy AlwaysAllow lets a drain take such pods
```

Let drains take the pods of a budget that are not ready, and take that back:

```bash
kubectl annotate pdb/api undrain.quench-works.com/allow-unhealthy=true
kubectl annotate pdb/api undrain.quench-works.com/restore=true
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/undrain:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `operator.interval` | `30s` | How often pods and budgets are read |
| `operator.after` | `5m` | How long too few pods may be ready before it is reported |
| `operator.remediate` | `true` | Grant the patch right for the opt-in fix; `false` reports and proposes only |
| `logLevel` | `info` | debug, info, warn or error |

## How it works

| Cause | What it means | Opt-in fix |
|---|---|---|
| `never allows` | The budget wants every pod it covers to stay, also when all are ready | None: run one more replica, or allow one to be away |
| `unhealthy pods` | Too few pods are ready | `unhealthyPodEvictionPolicy: AlwaysAllow`, so a drain may take the broken ones |
| `two budgets` | More than one budget covers the pod, and Kubernetes evicts no such pod | None: keep one |
| `not counted` | Kubernetes could not work the budget out | None: the reason is in the report |

The `DrainReport` CRD ships in `crds/`; Helm installs it once and leaves it on upgrade and uninstall.

## Uninstall

```bash
helm uninstall undrain -n undrain-system
kubectl delete crd drainreports.undrain.quench-works.com   # also removes every DrainReport
```

## Notes

- undrain never changes `minAvailable`, `maxUnavailable` or the selector of a budget, and never lowers the number of ready pods.
- Without the opt-in nothing changes; the DrainReport carries the patch it would apply in `status.proposedPatch`.
- A budget that somebody or a GitOps tool changes back is left alone.
- It does not say whether the pods fit on another node.
