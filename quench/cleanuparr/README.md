# Quenchworks Cleanuparr

Hardened [Cleanuparr](https://github.com/Cleanuparr/Cleanuparr): removes stalled, slow and malicious downloads from
the Sonarr, Radarr, Lidarr and Readarr queues and cleans up the download client. The image is built from source (the
Angular UI on Wolfi Node 26, the API on Wolfi's .NET 10 SDK) and runs as uid 1001 on a read-only root filesystem,
CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with the SQLite databases, data protection keys and logs on a volume at `/config`. Create the
admin account in the UI on the first visit. Apprise notifications work in API mode (point it at an Apprise API
server); the Apprise CLI is not in the image.

## Install

```bash
helm install cleanuparr oci://ghcr.io/quenchworks/charts/cleanuparr
kubectl port-forward svc/cleanuparr-cleanuparr 11011:11011
```

## Values

| Key | Default | Meaning |
|---|---|---|
| `persistence.*` | 1Gi | Databases, keys and logs |
| `timezone` | `UTC` | TZ for the logs and the schedules |
| `ingress.*` | off | Terminate TLS here |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/cleanuparr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
