# Quenchworks Jackett

Hardened [Jackett](https://github.com/Jackett/Jackett): a Torznab and TorrentPotato API proxy that turns tracker
searches into feeds for Sonarr, Radarr, Lidarr and download clients. The image builds the release tag as upstream's
pipeline does (the .NET 10 server published self-contained, the web UI and indexer definitions as static files). It
runs as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with everything Jackett keeps (ServerConfig.json with the API key and the admin password hash,
the configured indexers, logs) on a volume at `/config`.

## Install

```bash
helm install indexers oci://ghcr.io/quenchworks/charts/jackett
kubectl port-forward svc/indexers-jackett 9117:9117   # then open http://localhost:9117/
```

**Set an admin password in the web UI first: until then the UI has no login.** Keep the Service private (the
NetworkPolicy is on by default) until it is set. The API key the other apps use is shown at the top of the UI.

Jackett runs with `--NoUpdates`; upgrade with a new chart or image.

## Values

| Key | Default | Meaning |
|---|---|---|
| `timezone` | `UTC` | TZ for the logs |
| `persistence.*` | 2Gi | ServerConfig.json, the configured indexers and logs |
| `ingress.*` | off | Terminate TLS at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/jackett \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
