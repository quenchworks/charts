# Quenchworks Prowlarr

Hardened [Prowlarr](https://github.com/Prowlarr/Prowlarr): indexer manager and proxy for Sonarr, Radarr, Lidarr
and the other *arr apps. The image builds the release tag as upstream does: the .NET 10 server published
self-contained and the web UI with yarn on Node 24. It runs as uid 1001 on a read-only root filesystem, CVE-gated
at build, cosign-signed and pinned by digest.

The chart runs one pod with everything Prowlarr keeps (config.xml, the SQLite databases, logs, backups) on a
volume at `/config`. The API key comes from a Secret through `PROWLARR__AUTH__APIKEY`, so other apps can be
configured with it before Prowlarr first starts.

## Install

```bash
helm install indexers oci://ghcr.io/quenchworks/charts/prowlarr
kubectl port-forward svc/indexers-prowlarr 9696:9696   # then open http://localhost:9696/
kubectl get secret indexers-prowlarr-auth -o jsonpath='{.data.api-key}' | base64 -d   # the API key
```

The first visit asks for a UI username and password. Prowlarr's own updater is off (it runs as a docker install);
upgrade with a new chart or image.

## Values

| Key | Default | Meaning |
|---|---|---|
| `auth.apiKey` | random | The API key; generated once and kept on upgrade when empty |
| `auth.existingSecret` | `""` | Your own Secret with the key under `auth.existingSecretKey` |
| `timezone` | `UTC` | TZ for the logs and the schedules |
| `persistence.*` | 2Gi | config.xml, the databases, logs and backups |
| `ingress.*` | off | Terminate TLS at the Ingress; Prowlarr's own SSL option stays off |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/prowlarr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
