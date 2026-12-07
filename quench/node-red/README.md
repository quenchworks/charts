# Quenchworks Node-RED

Hardened [Node-RED](https://github.com/node-red/node-red), the low-code flow editor that wires APIs,
devices and services together. The image installs Node-RED from npm on Wolfi Node 24, runs as uid 1001,
and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install flows oci://ghcr.io/quenchworks/charts/node-red
kubectl get secret flows-node-red -o jsonpath='{.data.password}' | base64 -d   # user admin
kubectl port-forward svc/flows-node-red 1880:1880
```

The editor and the admin API need that login (`adminAuth`). The chart writes `settings.js` from a
ConfigMap; the admin password is read from the Secret at start and hashed there, so no hash is stored.

## Adding nodes

Installing nodes from the editor's palette manager is **off** in this image. Node-RED installs nodes with
npm, and npm and node-red's own tarball extraction carry a tar CVE (CVE-2026-140231) that is fixed only
in tar 8, so the image ships without npm. Flows that use the core nodes work as usual. To add nodes,
put them under `/data/node_modules` on the volume (for example from an init container that copies a
prepared `node_modules` tree) and restart the pod.

## Credentials

Node-RED encrypts `flows_cred.json` with `credentialSecret`, generated into the Secret on first install
and kept on upgrade. When you move `/data` to another release, bring that key (`admin.existingSecret`
with keys `password` and `credentialSecret`, or `credentialSecret`), or stored credentials are lost.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.username` | `admin` | The editor and admin API login |
| `admin.password` | generated | Kept in the Secret `<fullname>` (key `password`) |
| `admin.existingSecret` | `""` | A Secret with keys `password` and `credentialSecret` instead |
| `credentialSecret` | generated | The key that encrypts stored credentials |
| `logLevel` | `info` | Console log level |
| `settings` | `{}` | More `settings.js` entries, e.g. `httpNodeRoot`, `httpAdminRoot` |
| `persistence.*` | 2Gi RWO | The user directory `/data` |
| `tls.enabled` | `false` | HTTPS on 1880 from `/tls` (existing Secret, cert-manager, or self-signed) |
| `networkPolicy.enabled` | `true` | Allow ingress to 1880 only |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/node-red \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
