# Quenchworks Unpackerr

Hardened [Unpackerr](https://github.com/Unpackerr/unpackerr): extracts completed downloads for Sonarr, Radarr,
Lidarr and Readarr, or from watched folders, so the *arr apps can import them. RAR, 7z, zip and tar are decoded in
Go, so the image carries no unrar or 7z. The image builds the release tag with the Svelte web UI embedded into a
static Go binary. It runs as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned
by digest.

The chart runs one pod with unpackerr.conf (written on first start, with the web UI password hash) and the
extraction history on a volume at `/config`.

## Install

```bash
helm install unpackerr oci://ghcr.io/quenchworks/charts/unpackerr \
  --set 'extraEnvVars[0].name=UN_SONARR_0_URL' --set 'extraEnvVars[0].value=http://sonarr:8989' \
  --set 'extraEnvVarsSecret=unpackerr-env'   # holds UN_SONARR_0_API_KEY
kubectl port-forward svc/unpackerr-unpackerr 5656:5656   # then open http://localhost:5656/
```

**Log in as admin with the temporary password printed in the log on first start**
(`kubectl logs deploy/unpackerr-unpackerr | grep 'temporary UI password'`), then change it. Mount the download folders with
`extraVolumes` / `extraVolumeMounts` at the same paths the *arr apps and the download client use.

## Values

| Key | Default | Meaning |
|---|---|---|
| `timezone` | `UTC` | TZ for the logs |
| `extraEnvVars`, `extraEnvVarsSecret` | none | UN_* settings: apps, folders, API keys |
| `persistence.*` | 2Gi | unpackerr.conf and the history |
| `ingress.*` | off | Terminate TLS at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/unpackerr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
