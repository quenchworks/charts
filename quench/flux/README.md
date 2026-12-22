# Flux

[Flux](https://fluxcd.io) keeps a cluster in step with Git, OCI and Helm repositories.
This chart installs its four core controllers, and three optional ones, with their CRDs on QuenchWorks images,
each built from source: nonroot, read-only root filesystem, CVE-gated at build,
cosign-signed and pinned by digest.

| Controller | Version | Reconciles |
|---|---|---|
| source-controller | 1.10.3 | GitRepository, OCIRepository, HelmRepository, HelmChart, Bucket |
| kustomize-controller | 1.10.3 | Kustomization (with SOPS decryption) |
| helm-controller | 1.7.3 | HelmRelease |
| notification-controller | 1.10.2 | Provider, Alert, Receiver |
| image-reflector-controller (optional) | 1.3.1 | ImageRepository, ImagePolicy |
| image-automation-controller (optional) | 1.3.1 | ImageUpdateAutomation |
| source-watcher (optional) | 2.3.2 | ArtifactGenerator |

These are the versions Flux 2.10.2 ships. The three optional controllers are off by
default; turn one on with `--set controllers.image-reflector.enabled=true` (likewise
`image-automation` and `source-watcher`). Their CRDs are always installed. The
image-reflector keeps its tag database, and source-watcher its generated artifacts, in
an emptyDir, so both rebuild from their sources after a restart.

## Install

```sh
helm install flux oci://ghcr.io/quenchworks/charts/flux -n flux-system --create-namespace
```

Then add a GitRepository and a Kustomization (NOTES.txt prints an example). The flux CLI
works against this install with `--namespace flux-system`.

## Values

| Key | Default | Meaning |
|---|---|---|
| `controllers.<name>.enabled` | `true` | turn a controller off |
| `controllers.<name>.extraArgs` | `[]` | extra controller flags |
| `watchAllNamespaces` | `true` | reconcile Flux objects in every namespace |
| `clusterReconciler.enabled` | `true` | bind kustomize- and helm-controller to cluster-admin, as upstream does |
| `objectLevelIdentity.enabled` | `false` | let the controllers create ServiceAccount tokens, for objects with their own cloud identity |
| `webhookReceiver.service.type` | `ClusterIP` | the Service for Receiver webhooks |
| `logLevel` | `info` | `debug`, `info` or `error` |

`clusterReconciler.enabled: true` gives the two appliers cluster-admin: they apply
whatever your repositories hold. To restrict them, set it to false and give each
Kustomization and HelmRelease a `serviceAccountName` with the roles it needs.

The CRDs ship in `crds/`, so Helm installs them once and does not upgrade or delete
them; apply a newer chart's `crds/` by hand when upgrading across Flux minors.

## Upgrading to Flux 2.10

1. **Object identity:** if a source, Provider or image object sets
   `serviceAccountName` to reach a cloud provider, set
   `objectLevelIdentity.enabled=true`. Flux 2.10 dropped the token permission from its
   default roles, and such objects fail without it. kustomize- and helm-controller keep
   it through cluster-admin while `clusterReconciler.enabled` is true.
2. **Alerts and Providers** are now `notification.toolkit.fluxcd.io/v1`. `v1beta3` is
   still served, but `v1` has no `Alert.spec.summary` (use `eventMetadata.summary`) and
   no `Provider.spec.interval`, and TLS and proxy settings leave `Provider.spec.secretRef`
   for `certSecretRef` and `proxySecretRef`.
3. **Image tags** are rescanned once after the upgrade, because their database moved to
   the Flux artifact storage.
4. Apply the CRDs, then upgrade:

```sh
helm pull oci://ghcr.io/quenchworks/charts/flux --untar
kubectl apply --server-side --force-conflicts -f flux/crds/
helm upgrade flux oci://ghcr.io/quenchworks/charts/flux -n flux-system
```

## Release gate

The release gate installs the chart on kind and runs three real reconciliations: a
GitRepository plus Kustomization that deploys podinfo, a HelmRelease that installs the
QuenchWorks opa chart from its OCI registry, and a notification Provider and Alert,
each of which must go Ready.

The chart depends on the `quench-common` chart from `oci://ghcr.io/quenchworks/charts`.
