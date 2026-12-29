# Quenchworks unprobe

[unprobe](https://github.com/quenchworks/unprobe) finds containers that their own liveness probe keeps restarting, says
why the probe failed, reports it per workload, and gives the probe more time where you opt in. QuenchWorks builds it
from source onto a minimal, nonroot, CVE-gated image, cosign-signed and pinned by digest.

A liveness probe that is too strict restarts a healthy container, and `kubectl get pod` shows only a crash loop with
exit code 137. The kubelet's events name the probe, for an hour. unprobe reads them, keeps what they said, and tells a
probe that ran out of time from a probe that is right. One Deployment, no node agent, no access to the kubelet.

## Install

```bash
helm install unprobe oci://ghcr.io/quenchworks/charts/unprobe -n unprobe-system --create-namespace
kubectl get probereports -A
```

`unprobe top` gives the same answer with nothing installed:

```
NAMESPACE    POD                          CONTAINER  PROBE     KILLS  LAST  CAUSE        ADVICE
unprobe-e2e  slow-answer-d8d867699-chj6n  app        liveness  3      4s    slow answer  raise livenessProbe.timeoutSeconds to 3
unprobe-e2e  slow-start-5d87689bdb-bw8gs  app        liveness  3      5s    slow start   add a startupProbe that waits up to 1m0s
unprobe-e2e  watcher-7865cd8dd5-qhsv5     app        liveness  3      9s    slow answer  raise livenessProbe.timeoutSeconds to 3
unprobe-e2e  broken-d4d98d9b9-qz2fp       app        liveness  1      10s   failing      not a matter of time: read the container's log
unprobe-e2e  stopped-85778bbbb5-j65np     app        liveness  1      10s   failing      not a matter of time: read the container's log
```

Let it fix a workload, and take the fix back:

```bash
kubectl annotate deploy/api unprobe.quench-works.com/widen=true
kubectl annotate deploy/api unprobe.quench-works.com/restore=true
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/unprobe:<version> \
  --certificate-identity-regexp '^https://github.com/quenchworks/images/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Value | Default | Meaning |
|---|---|---|
| `operator.interval` | `30s` | How often pods and events are read |
| `operator.keep` | `1h` | How long a kill counts after it happened |
| `operator.maxTimeout` | `30s` | Largest `timeoutSeconds` to suggest or set |
| `operator.maxStartup` | `10m` | Longest a `startupProbe` may wait |
| `operator.remediate` | `true` | Grant patch rights for the opt-in fix; `false` reports and proposes only |
| `logLevel` | `info` | debug, info, warn or error |

## How it works

| Cause | How it is recognised | Opt-in fix |
|---|---|---|
| `slow start` | Refused, and killed at the first chance after a start; or the startup probe gave up the same way | Add a `startupProbe`, or let it wait three times as long |
| `slow answer` | The check itself ran out of time | Raise `timeoutSeconds` three times |
| `failing` | An error answer, or a container that answered before and then stopped | None: the probe may well be right |

The `ProbeReport` CRD ships in `crds/`; Helm installs it once and leaves it on upgrade and uninstall.

## Uninstall

```bash
helm uninstall unprobe -n unprobe-system
kubectl delete crd probereports.unprobe.quench-works.com   # also removes every ProbeReport
```

## Notes

- Giving a probe more time changes the pod template, so the workload rolls once. Bare Pods and Jobs are reported only.
- Without the opt-in nothing changes; the ProbeReport carries the patch it would apply in `status.proposedPatch`.
- unprobe never makes a probe stricter, never removes one of yours, and never changes a readiness probe.
- The kubelet sends few events about a container that restarts all the time, so the number of kills is a lower bound.
