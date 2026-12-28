# Quenchworks Transmission

Hardened [Transmission](https://github.com/transmission/transmission): a BitTorrent client. The image runs
transmission-daemon with the web UI and the RPC API that Sonarr, Radarr and Prowlarr use as a download client. It is
built from the release tarball with CMake on Wolfi's libevent, curl and OpenSSL, the web UI rebuilt from its
lockfile, and runs as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with settings.json and the resume files on a volume at `/config` and the data on a second
volume at `/downloads`. The RPC login comes from a Secret (a random password generated once) and is required on
every start.

## Install

```bash
helm install transmission oci://ghcr.io/quenchworks/charts/transmission
kubectl get secret transmission-transmission-auth -o jsonpath='{.data.password}' | base64 -d; echo
kubectl port-forward svc/transmission-transmission 9091:9091   # then open http://localhost:9091/transmission/web/
```

Point the *arr apps at host `transmission`, port 9091, URL base `/transmission/`. Share the downloads volume with
them (`downloads.existingClaim`) at the same path.

## Values

| Key | Default | Meaning |
|---|---|---|
| `auth.username`, `auth.password` | `admin`, random | The RPC login; `auth.existingSecret` holds your own |
| `rpc.allowed` | `*.*.*.*` | Source IPs the RPC server accepts (rpc-whitelist) |
| `settings` | `{}` | Seed for settings.json on the first start |
| `persistence.*` | 1Gi | settings.json, resume and .torrent files |
| `downloads.*` | 50Gi | The downloaded data |
| `ingress.*` | off | Terminate TLS at the Ingress |

The chart exposes only the RPC port; incoming peer connections (51413 TCP and UDP) need a Service of your own.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/transmission \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
