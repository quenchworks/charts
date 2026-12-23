# Quenchworks kueue

[Kueue](https://kueue.sigs.k8s.io) 0.21.2 on the QuenchWorks image (built from
source, nonroot, CVE-gated at build, pinned by digest, cosign-signed). It decides
when a batch workload may start and on which resource flavors: Jobs, JobSets,
RayJobs and Kubeflow jobs wait in a `LocalQueue` until their `ClusterQueue` has
quota, then Kueue unsuspends them.

The chart is upstream's release manifest (`manifests.yaml` of v0.21.2) with the
namespace and the image templated: the eleven CRDs, the controller, its webhooks
and certificate rotation, the visibility API server, and upstream's RBAC
including the aggregated `kueue-batch-admin`/`-user` roles.

## Install

```bash
helm install kueue oci://ghcr.io/quenchworks/charts/kueue -n kueue-system --create-namespace
```

NOTES shows a minimal `ResourceFlavor`, `ClusterQueue` and `LocalQueue`.

## Values

| Key | Default | Notes |
|---|---|---|
| `image.repository` / `.digest` | our image | pinned by digest |
| `replicaCount` | `1` | leader election is on; extra replicas are standbys |
| `config` | `{}` | controller settings, merged over upstream's |
| `resources` | upstream's | of the controller |

The controller starts with upstream's configuration
([`files/controller-config.yaml`](files/controller-config.yaml)). `config` is merged over it, and a change restarts
the controller. For example, to hold Jobs that name no queue:

```yaml
config:
  manageJobsWithoutQueueName: true
```

`manageJobsWithoutQueueName: true` also stops Jobs that already run without a queue.

A list replaces the default list, so `config.integrations.frameworks` has to name every kind of work that you want.

## Notes

- Object names are upstream's (`kueue-controller-manager`, `kueue-webhook-service`,
  the `kueue-*` ClusterRoles and webhook configurations), so install Kueue once per
  cluster.
- Kueue writes its own webhook certificate into Secret `kueue-webhook-server-cert`
  and the CA into both webhook configurations. Right after install the webhooks
  refuse calls for a few seconds until that certificate exists: retry a create
  that fails with a webhook error.
- Helm installs the CRDs on first install and never upgrades or deletes them.
  Apply the new `crds/crds.yaml` yourself before upgrading across Kueue releases.
- Kueue 0.21 serves only `v1beta2`; `v1beta1` is gone. Move every object to
  `v1beta2` and drop `v1beta1` from each CRD's `status.storedVersions` before
  applying the 0.21 CRDs, or the API server rejects them.
