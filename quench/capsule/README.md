# Capsule

[Capsule](https://projectcapsule.dev) adds multi-tenancy to a shared Kubernetes cluster. A `Tenant`
groups namespaces under one set of owners, and the controller applies the tenant's quotas,
network policies, allowed registries, ingress and storage classes to every namespace in it. This
chart runs the controller on the QuenchWorks image, built from source, nonroot, CVE-gated at
build, cosign-signed and pinned by digest.

## Install

```sh
helm install capsule oci://ghcr.io/quenchworks/charts/capsule -n capsule-system --create-namespace
```

No cert-manager is needed. The controller generates its own CA into the Secret `<release>-tls`,
registers the webhook configurations `<release>-webhook` and injects the CA into them and into
the Tenant CRD's conversion webhook.

Members of the groups in `capsuleUsers` (default `projectcapsule.dev`) who own a tenant can create
namespaces, and each new namespace joins their tenant. Users who own no tenant are refused.

## CRDs

Eleven CRDs install from `crds/` on the first install; Helm does not upgrade them, so apply `crds/`
from the new chart version before upgrading across Capsule releases. The Tenant CRD serves
v1beta1 and v1beta2 through a conversion webhook that points at this release's Service, so it is
a template and upgrades with the chart. It keeps `helm.sh/resource-policy: keep`: uninstalling
the chart leaves it, and with it every Tenant.

## Upgrading to Capsule 0.16

0.16 fixes three security advisories: a StorageClass allow-list bypass, hostname rules skipped for
some HTTPRoutes, and scale requests that skipped the replication webhooks.

It also splits the controller in two. The new `<release>-replications` Deployment runs the
TenantResource and GlobalTenantResource controllers, with the same values as the core one, so plan
for a second pod per replica. During the upgrade it waits for the old controller to stop, then takes
over. Apply the CRDs first:

```sh
helm show crds oci://ghcr.io/quenchworks/charts/capsule | kubectl apply --server-side --force-conflicts -f -
```

## Uninstall

`helm uninstall` runs a Job on the QuenchWorks kubectl image that deletes what the controller
created at runtime: the two webhook configurations and the `capsule-namespace-provisioner` and
`capsule-namespace-deleter` ClusterRoles and bindings. The namespace webhook fails closed, so a
leftover configuration would block namespace changes in the whole cluster.

## Values

| Key | Default | Description |
|---|---|---|
| `image.repository` | `ghcr.io/quenchworks/images/capsule` | Controller image |
| `image.digest` | pinned | Rewritten on every image release |
| `replicaCount` | `1` | Replicas of each of the two controllers; leader election is always on, extras are standbys |
| `capsuleUsers` | `[{kind: Group, name: projectcapsule.dev}]` | Who can own tenants and create namespaces |
| `administrators` | `[]` | Users or groups that administer every tenant |
| `forceTenantPrefix` | `false` | Require namespaces named `<tenant>-...` |
| `protectedNamespaceRegex` | `""` | Namespaces no tenant can claim |
| `allowServiceAccountPromotion` | `false` | Let owners promote ServiceAccounts to owners |
| `logLevel` | `info` | `debug`, `info` or `error` |
| `workers` | `1` | Concurrent reconciles per controller |
| `extraArgs` | `[]` | More controller flags |
| `cleanup.image` | pinned kubectl | Image for the uninstall Job |
| `resources` | see values | Resources of each controller |

The full CapsuleConfiguration, with every webhook rule, is in `templates/configuration.yaml`.

## Not included

Upstream's capsule-proxy subchart, cert-manager certificates, Grafana dashboards, PrometheusRules
and API priority and fairness objects. The controller serves metrics on the `<release>-metrics`
Service, port 8080.

## RBAC

The controller is bound to `cluster-admin`, as upstream does: it grants tenant owners their
RoleBindings in every tenant namespace, and Kubernetes only lets it grant what it holds.
