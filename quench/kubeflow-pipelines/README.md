# Quenchworks kubeflow-pipelines

Hardened [Kubeflow Pipelines](https://www.kubeflow.org/docs/components/pipelines/)
v2: build machine learning pipelines out of containers, run them on demand or on
a schedule, and keep a record of every run and artifact. The images are nonroot,
CVE-gated and pinned by digest. Argo Workflows, MySQL and SeaweedFS come with it;
you can bring your own.

## Before you install

- **Kubeflow Pipelines has no login of its own.** Anyone who reaches the web UI
  can run containers in the namespace and read every artifact. The chart answers
  inside the namespace only. Put a login in front of the Ingress before you open it.
- **One install per namespace.** Kubeflow finds its parts by fixed names.
- **One Argo Workflows controller per cluster.** It watches every namespace. If
  you already run one, set `argo-workflows.enabled=false` and see below.

## Install

```bash
helm install kfp oci://ghcr.io/quenchworks/charts/kubeflow-pipelines \
  --namespace kubeflow --create-namespace
kubectl port-forward -n kubeflow svc/ml-pipeline-ui 8080:80
```

Open <http://localhost:8080>, or use the Python SDK:

```python
import kfp
kfp.Client(host="http://localhost:8080/pipeline").create_run_from_pipeline_func(my_pipeline)
```

## What is different from upstream

- **Steps get only the permissions they use.** Upstream lets every step read all
  Secrets and manage all pods, Deployments and Jobs of the namespace. Here a step
  can read its own pod, the launcher settings and the artifact store's keys, and
  manage volume claims. Add more with `steps.extraRules`.
- **Steps may not run as root** unless you allow it (`steps.runAsNonRoot=false`).
- **Random passwords.** Upstream installs MySQL with an empty root password and
  the store with `minio` / `minio123`.
- **ML Metadata is a current build.** Upstream pins 1.14.0. This chart runs
  1.22.0, compiled against current libraries. That release has no search
  filters, so the driver and launcher images carry a small patch that filters the
  executions themselves.
- **v2 pipelines only.** The cache webhook, metadata writer, visualization server
  and TensorBoard viewer serve v1 pipelines and are left out. v1 pipelines are
  refused. Caching works for v2.

Not included: multi-user mode (Istio and Kubeflow profiles), and PostgreSQL.

## Step images that run as root

Many public images do, `python:3.12` among them. A step like that stops with
`container has runAsNonRoot and image will run as root`. Either run them as
another user:

```yaml
steps:
  runAsUser: 1001
```

or allow root with `steps.runAsNonRoot: false`.

## Use your own Argo Workflows

```yaml
argo-workflows:
  enabled: false
```

Give your controller the `artifactRepository` of the ConfigMap
`workflow-controller-configmap` that this chart still creates, or the UI cannot
show the logs of steps whose pods are gone.

## Use your own database and store

Create both Secrets first.

```yaml
mysql:
  enabled: false
externalDatabase:
  host: mysql.db.svc
  user: kubeflow          # all rights on the databases mlpipeline and metadb
  existingSecret: my-db   # key: password
seaweedfs:
  enabled: false
externalObjectStore:
  host: s3.eu-central-1.amazonaws.com
  region: eu-central-1
objectStoreSecret:
  name: my-s3             # keys: accesskey, secretkey
bucket: my-pipelines
```

## Backups

Back up MySQL and the store together: the database points at files in the store.

## Verify the images

```bash
cosign verify ghcr.io/quenchworks/images/kfp-api-server \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/kfp-api-server \
  --owner quenchworks
```

## Values

| Key | Default | Notes |
| --- | --- | --- |
| `images.*.digest` | (CI-written) | Charts pin by digest, never a tag. |
| `clusterDomain` | `cluster.local` | |
| `timezone` | `UTC` | For recurring runs. |
| `cache.enabled` | `true` | Answer unchanged steps from an earlier run. |
| `runsRetention` | `""` | Delete finished runs after e.g. `720h`. |
| `workflowTTLSeconds` | `86400` | When finished pods leave the cluster. Runs stay. |
| `steps.runAsNonRoot` / `.runAsUser` | `true` / `null` | The containers of your pipelines. |
| `steps.extraRules` | `[]` | More RBAC rules for steps. |
| `steps.serviceAccountAnnotations` | `{}` | On the ServiceAccount `pipeline-runner`. |
| `bucket` | `mlpipeline` | Created when missing. |
| `objectStoreSecret.*` | `mlpipeline-minio-artifact` | The Secret with the store's keys. |
| `seaweedfs.enabled` / `externalObjectStore.*` | `true` | |
| `mysql.enabled` / `externalDatabase.*` | `true` | |
| `databases.*` | `mlpipeline`, `metadb` | Created when missing. |
| `argo-workflows.enabled` | `true` | |
| `apiServer`, `ui` | 1 replica each | `replicaCount`, `resources` |
| `service.type` / `.port` | `ClusterIP` / `80` | The web UI, `ml-pipeline-ui`. |
| `networkPolicy.enabled` | `true` | Same namespace only; `allowExternal: true` opens the web UI. |
| `ingress.enabled`             | `false`                               | Create an Ingress. |
| `ingress.className`           | `""`                                  | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                                  | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                                | Backend port. Unset resolves `service.port`.        |
| `ingress.hosts`               | `[]`                                  | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                                  | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

## Security

Every pod of the chart runs nonroot (uid 1001) on a read-only root filesystem
with all capabilities dropped. The parts talk to each other without encryption
inside the namespace. A step can reach the metadata server and the API server:
run only pipelines you trust, or give each team its own namespace and install.
