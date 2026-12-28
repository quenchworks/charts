# Quenchworks Portainer

Hardened [Portainer CE](https://github.com/portainer/portainer), a web UI and API for managing
Docker, Swarm and Kubernetes environments, CVE-gated, cosign-signed and pinned by digest. The image
is built from source (the webpack UI and the Go server) on a nonroot Wolfi base.

## Install

```bash
helm install portainer oci://ghcr.io/quenchworks/charts/portainer
kubectl get secret portainer-portainer -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl port-forward svc/portainer-portainer 9443
```

Open `https://localhost:9443` and sign in as `admin` with that password.

## Admin

Upstream asks for a setup token from the logs before it creates the first admin. The chart creates
the admin at first start instead, from the Secret `<fullname>` (`admin-password`, generated and
kept across upgrades, or `admin.password` / `admin.existingSecret`). Portainer uses it only while
no admin exists; change the password in the app afterwards.

## Managing this cluster

With `rbac.create: true` (the default, as upstream's chart does) the ServiceAccount is bound to
`cluster-admin` and its token is mounted, so the local Kubernetes environment (Environments > Add
environment > Kubernetes, local) manages this cluster. Set `rbac.create: false` to manage only
remote environments; no token is mounted then.

Edge agents connect back on the tunnel port 8000: turn it on with `edge.enabled`.

## Storage

`/data` holds Portainer's BoltDB database, certificates and stack files, on a
PersistentVolumeClaim. One replica with `Recreate`.

## TLS

The HTTPS listener on 9443 is always on. With `tls.enabled` it serves a certificate from
`tls.existingSecret`, else a cert-manager `Certificate`, else a Helm-generated CA (`ca.crt` in the
Secret `<fullname>-tls`); without it Portainer makes its own self-signed one. `httpDisabled: true`
turns off HTTP on 9000.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/portainer \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `admin.password` / `existingSecret` | generated | the first admin's password (12+ characters) |
| `rbac.create` | `true` | cluster-admin binding and token for the local environment |
| `httpDisabled` | `false` | serve only HTTPS |
| `edge.enabled` | `false` | Edge agent tunnel on 8000 |
| `extraArgs` | `[]` | more Portainer flags |
| `persistence.size` | `5Gi` | The `/data` volume |
| `service.port` / `httpsPort` / `edgePort` | `9000` / `9443` / `8000` | Service ports |
| `tls.enabled` | `false` | serve the chart's certificate on 9443 |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` (2nd choice) |
| `tls.selfSigned.validityDays` | `365` | otherwise Helm generates a CA + certificate |
