# Quenchworks Bazarr

Hardened [Bazarr](https://github.com/morpheus65535/bazarr): a subtitle manager for Sonarr and Radarr libraries
that searches providers, downloads, syncs and translates subtitles. The image builds the release tag on Python 3.13
with the web UI built on Node 24; every vendored library keeps its package metadata, so the CVE gate sees each one.
It runs as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with everything Bazarr keeps (config.yaml with the API key and the login, the SQLite
database, logs, backups) on a volume at `/config`.

## Install

```bash
helm install subtitles oci://ghcr.io/quenchworks/charts/bazarr
kubectl port-forward svc/subtitles-bazarr 6767:6767   # then open http://localhost:6767/
```

**Set a login first (Settings > General > Security): until then the web UI has none.** Keep the Service private
(the NetworkPolicy is on by default) until it is set. Bazarr writes subtitles next to the media files, so mount
the media read-write at the same paths Sonarr and Radarr use (`extraVolumes`, `extraVolumeMounts`).

Bazarr runs with `--no-update`; upgrade with a new chart or image.

## Values

| Key | Default | Meaning |
|---|---|---|
| `timezone` | `UTC` | TZ for the logs and the schedules |
| `persistence.*` | 2Gi | config.yaml, the database, logs and backups |
| `ingress.*` | off | Terminate TLS at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/bazarr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
