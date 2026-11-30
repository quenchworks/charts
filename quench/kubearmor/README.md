# Quenchworks KubeArmor

Hardened [KubeArmor](https://github.com/kubearmor/KubeArmor), runtime enforcement for workloads,
with all four images built from source, CVE-gated, cosign-signed and pinned by digest. A daemon on
every node restricts what the processes in each pod may execute, read and reach, enforced in the
kernel with BPF-LSM or AppArmor. KubeArmorPolicy CRDs say what to allow, audit or block.

| Component | Workload | Image |
|---|---|---|
| Daemon (enforcer and event monitor) | DaemonSet `kubearmor` | `kubearmor` |
| Per-node BPF compile | init container of `kubearmor` | `kubearmor-init` |
| Policy controller (admission webhook) | Deployment `kubearmor-controller` | `kubearmor-controller` |
| Alert and log relay | Deployment `kubearmor-relay`, Service `kubearmor` | `kubearmor-relay-server` |

## Install

```bash
helm install kubearmor oci://ghcr.io/quenchworks/charts/kubearmor -n kubearmor --create-namespace
```

One install per cluster. The daemon, relay, controller and the `karmor` CLI find each other by
upstream's fixed names (`kubearmor`, `kubearmor-relay`, `kubearmor-controller`, `kubearmor-config`),
so the chart does not prefix them with the release name.

Nodes need:

- a kernel with BTF (`/sys/kernel/btf/vmlinux`). The init container compiles the system monitor
  against it on each node; kernels without BTF are not supported.
- BPF-LSM (`bpf` in `/sys/kernel/security/lsm`) or AppArmor. The release gate runs on BPF-LSM; the
  AppArmor enforcer (with `apparmor_parser` built from AppArmor 4.1.8) ships but is not gate-tested yet.
  Many distributions enable BPF-LSM with `lsm=...,bpf` on the kernel command line.
- containerd, at `daemon.containerdSocket`.

The daemon runs as root with a capability set (not privileged) and `hostNetwork`; the controller
and relay run nonroot.

## Block something

Pods created after the install are annotated by the controller. Block reads of `/etc/passwd` in
pods labelled `app=web`:

```yaml
apiVersion: security.kubearmor.com/v1
kind: KubeArmorPolicy
metadata: { name: block-passwd, namespace: default }
spec:
  selector: { matchLabels: { app: web } }
  file:
    matchPaths:
      - path: /etc/passwd
  action: Block
```

`cat /etc/passwd` in such a pod then fails with `Permission denied`, and the alert reaches the relay:

```bash
kubectl -n kubearmor logs deploy/kubearmor-relay -f
```

## Verify the images

```bash
cosign verify ghcr.io/quenchworks/images/kubearmor \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `daemon.containerdSocket` | `/var/run/containerd/containerd.sock` | The node's containerd socket |
| `daemon.extraArgs` | `[]` | Extra daemon flags, e.g. `-enableKubeArmorHostPolicy` |
| `daemon.tolerations` | tolerate all | Run on every node, control plane included |
| `controller.failurePolicy` | `Ignore` | `Fail` blocks pod creation while the webhook is down |
| `controller.annotateExisting` | `false` | Annotate pods that ran before the install |
| `relay.enabled` | `true` | Deploy the relay and the `kubearmor` Service |
| `relay.stdoutAlerts` | `true` | Print alerts in the relay log |
| `config.defaultFilePosture` / `defaultNetworkPosture` / `defaultCapabilitiesPosture` | `audit` | What happens to operations an allow-list policy does not name: `audit` or `block` |
| `config.visibility` | `process,network` | Events the daemon reports |
| `imagePullSecrets` | `[]` | Pull secrets for every workload |
