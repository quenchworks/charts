# Quenchworks Tautulli

Hardened [Tautulli](https://github.com/Tautulli/Tautulli): monitoring, watch history, statistics and
notifications for a Plex Media Server. The image builds the release tag on Python 3.14. Upstream bundles its
Python libraries in `lib/` without package metadata, so a scanner cannot see them; the image installs the pinned
`requirements.txt` as real packages instead, and keeps in `lib/` only what PyPI does not carry (upstream's patched
facebook-sdk and gntp, and its password helper). It runs as uid 1001 on a read-only root filesystem. The image is
CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with everything Tautulli keeps (config.ini, the history database, logs, backups) on a
volume at `/config`.

## Install

```bash
helm install plexstats oci://ghcr.io/quenchworks/charts/tautulli
kubectl port-forward svc/plexstats-tautulli 8181:8181   # then open http://localhost:8181/
```

The setup wizard signs in to Plex, picks the server, and sets a Tautulli username and password. **Until the
wizard is done the web UI has no login**: keep the Service private (the NetworkPolicy is on by default) until then.

Tautulli runs in its `docker` install type: it reports its version from the image and its own updater is off.
Upgrade with a new chart or image.

## Values

| Key | Default | Meaning |
|---|---|---|
| `timezone` | `UTC` | TZ for the history and the schedules |
| `persistence.*` | 2Gi | config.ini, the history database, logs, cache and backups |
| `ingress.*` | off | Terminate TLS at the Ingress; Tautulli's own HTTPS option stays off |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/tautulli \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
