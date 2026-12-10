# Quenchworks cross-seed

Hardened [cross-seed](https://github.com/cross-seed/cross-seed): finds torrents on your indexers that match data you
already seed and injects them into your torrent client (qBittorrent, Transmission, Deluge, rTorrent). The image runs
`cross-seed daemon` with its API on 2468, built from source on Wolfi Node 24, as uid 1001 on a read-only root
filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with the SQLite database, the torrent cache and logs on a volume at `/config`. The API key
comes from a Secret (48 random characters generated once, kept on upgrade).

## Install

`config` is a whole config.js, so start from upstream's
[template](https://github.com/cross-seed/cross-seed/blob/master/src/config.template.cjs). It holds indexer and
client credentials, so the chart stores it in a Secret.

```bash
helm install cross-seed oci://ghcr.io/quenchworks/charts/cross-seed --set-file config=config.js
```

Without `config`, the image writes the template to the volume on first start; the daemon then needs a torrent client
before it starts (`extraArgs: ["--torrent-clients", "qbittorrent:http://user:pass@qbittorrent:8080", "--match-mode", "strict", "--no-season-from-episodes"]`, or linkDirs for flexible matching).

## Values

| Key | Default | Meaning |
|---|---|---|
| `config` | empty | config.js, stored in a Secret and mounted at /config/config.js |
| `existingConfigSecret` | empty | Your own Secret with a config.js key |
| `extraArgs` | `[]` | Extra `cross-seed daemon` flags |
| `auth.apiKey` | random | The API key; `auth.existingSecret` holds your own |
| `persistence.*` | 1Gi | Database, torrent cache and logs |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/cross-seed \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
