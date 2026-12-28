# Quenchworks Tracee

Hardened [Tracee](https://github.com/aquasecurity/tracee), eBPF runtime
security, with the image built from source, CVE-gated, cosign-signed and
pinned by digest. An agent on every node traces syscalls and kernel events,
runs Tracee's behavioral signatures over them, and names the container each
event came from.

## Install

```bash
helm install tracee oci://ghcr.io/quenchworks/charts/tracee -n kube-system
```

Nodes need a kernel with BTF (`/sys/kernel/btf/vmlinux`), which every current
distribution ships. The agent runs **privileged as root with host PID**: it
loads eBPF programs into the kernel. It mounts the node's `/etc/os-release`,
`/sys/kernel/security` and, for container enrichment, the container runtime
socket read-only.

## Watch events

```bash
kubectl logs -n kube-system ds/tracee-tracee -f
```

With the default `events: []`, Tracee runs its built-in signatures and logs
only detections. To trace raw events instead:

```yaml
events: [sched_process_exec, security_file_open]
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/tracee \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `events` | `[]` | `--events`; empty runs the default signatures |
| `output` | `[json]` | `--output`, one entry per flag |
| `containerRuntime.name` / `socket` | `containerd`, `/run/containerd/containerd.sock` | Runtime for container enrichment; empty socket turns it off |
| `metrics` | `true` | Prometheus metrics at `:3366/metrics` |
| `extraArgs` | `[]` | Raw extra flags |
| `tolerations` | tolerate all | Run on every node, control plane included |
| `resources` | 100m / 256Mi requests | Agent resources |
| `imagePullSecrets` | `[]` | Pull secrets |
