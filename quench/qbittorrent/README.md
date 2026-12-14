# qBittorrent

Hardened [qBittorrent](https://github.com/qbittorrent/qBittorrent) (qbittorrent-nox): the headless BitTorrent
client with its web UI and Web API, the download client Sonarr, Radarr and Lidarr hand releases to. The image is
built from source with libtorrent-rasterbar 2.0 and Qt 6, runs as uid 1001 on a read-only root filesystem and is
pinned by digest.

The chart runs one pod with the qBittorrent profile (settings, the torrent list, resume data, logs) on a volume at
`/config` and downloads on a second volume at `/downloads`, the default save path.

## Install

```bash
helm install torrents oci://ghcr.io/quenchworks/charts/qbittorrent
kubectl port-forward svc/torrents-qbittorrent 8080:8080   # then open http://localhost:8080/
kubectl logs deploy/torrents-qbittorrent | grep "temporary password"   # log in as admin with it
```

Set a permanent password under Tools > Options > Web UI. To share downloads with Sonarr or Radarr, create a
ReadWriteMany claim and pass it as `downloads.existingClaim`, mounted at the same path in both.

## Values

| Key | Default | Meaning |
|---|---|---|
| `persistence.*` | 1Gi | The profile at /config |
| `downloads.*` | 50Gi | The default save path at /downloads; `existingClaim` to share it |
| `timezone` | `UTC` | TZ for the logs and the schedules |
| `ingress.*` | off | Terminate TLS at the Ingress; qBittorrent's own HTTPS option stays off |

Incoming peer connections need the listening port (Tools > Options > Connection) exposed, for example through a
`LoadBalancer` Service of your own; without it qBittorrent still downloads through outgoing connections.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/qbittorrent \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
