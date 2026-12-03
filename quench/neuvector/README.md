# Quenchworks NeuVector

Hardened [NeuVector](https://github.com/neuvector/neuvector) container security, with all four images built
from source, CVE-gated, cosign-signed and pinned by digest. Runtime protection, network segmentation and
DLP, admission control and vulnerability scanning for the whole cluster.

| Component | Workload | Image |
|---|---|---|
| Controller (policy, REST API on 10443, admission webhooks) | Deployment `neuvector-controller-pod` | `neuvector-controller` |
| Enforcer (one per node) | DaemonSet `neuvector-enforcer-pod` | `neuvector-enforcer` |
| Scanner (CVE database) | Deployment `neuvector-scanner-pod` | `neuvector-scanner` |
| Web console (HTTPS 8443) | Deployment `neuvector-manager-pod` | `neuvector-manager` |

## Install

```bash
kubectl create namespace neuvector
helm install neuvector oci://ghcr.io/quenchworks/charts/neuvector -n neuvector
```

**One release per namespace.** The controller finds its ServiceAccounts (`controller`, `enforcer`,
`scanner`), its RBAC (`neuvector-binding-*`), its Secrets and its webhook Services by fixed names, so the
chart creates them under exactly those names.

The controller and the enforcer run **privileged as root**, the enforcer with host PID: they read the
container runtime socket and the host's `/proc` and cgroups to map and enforce every container. The scanner
and the console run nonroot with a read-only root filesystem. Set `runtimeSocket` if the nodes do not use
containerd at `/var/run/containerd/containerd.sock`.

## First login

User `admin`, password from the bootstrap Secret (generated once and kept across upgrades, or set
`bootstrapPassword`):

```bash
kubectl -n neuvector get secret neuvector-bootstrap-secret -o jsonpath='{.data.bootstrapPassword}' | base64 -d
kubectl -n neuvector port-forward svc/neuvector-service-webui 8443
```

NeuVector asks for a new admin password on that first login.

## Internal TLS

The controller, enforcers and scanner talk over mutual TLS. The chart generates that CA and certificate once
(Secret `neuvector-internal-cert`, kept across upgrades) instead of running upstream's cert-upgrader CronJob.
To rotate it, delete the Secret and run `helm upgrade`, then restart the NeuVector pods.

## High availability

`controller.replicas: 3` forms a three-member controller cluster (never 2). Keep configuration across
restarts with `controller.persistence.enabled: true`, which needs a ReadWriteMany storage class.

## Values

See [values.yaml](values.yaml): image digests, replicas, resources, node selection and tolerations per
component, `searchRegistries`, `runtimeSocket`, `bootstrapPassword` and the API and console service types.
