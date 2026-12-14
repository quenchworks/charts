# Quenchworks TubeArchivist

Hardened [TubeArchivist](https://github.com/tubearchivist/tubearchivist): a self-hosted YouTube archive that
subscribes to channels and playlists, downloads with yt-dlp, and indexes videos, comments and subtitles for search.
The image builds the release from source on Wolfi Python 3.14 with the React frontend built in, AtomicParsley
compiled from its tag and ffmpeg from Wolfi. yt-dlp solves YouTube's JavaScript challenges with Wolfi's bun instead
of deno, whose Rust crates carry fixable CVEs. It runs as uid 1001 on a read-only root filesystem and is CVE-gated at
build, cosign-signed and pinned by digest.

The chart runs TubeArchivist with the bundled QuenchWorks Elasticsearch (the search index) and Valkey (Celery's
broker), keeps downloads and the cache on two PersistentVolumeClaims, and generates the admin password once.

## Install

```bash
helm install tube oci://ghcr.io/quenchworks/charts/tubearchivist \
  --set hosts[0]=https://tube.example.com
kubectl get secret tube-tubearchivist -o jsonpath='{.data.password}' | base64 -d
```

Sign in as `admin` with that password. Django accepts requests and sign-in posts only for the URLs in `hosts` (and
localhost, for `kubectl port-forward`), so list the URL an Ingress serves.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `hosts` | `[]` | URLs or host names TubeArchivist is reached at (`TA_HOST`) |
| `admin.username` | `admin` | Created at the first start |
| `admin.existingSecret` | `""` | Secret with key `password` instead of the generated one |
| `persistence.media.size` | `50Gi` | Downloads, thumbnails and subtitles at `/youtube` |
| `persistence.cache.size` | `5Gi` | Cache, imports and backups at `/cache` |
| `persistence.*.existingClaim` | `""` | Use your own PVC |
| `elasticsearch.enabled` | `true` | Bundled Elasticsearch, 1g heap, snapshots under its `/data/snapshot` |
| `externalElasticsearch.url` | `""` | With `elasticsearch.enabled=false`: your Elasticsearch 8 or 9, signed in as `elastic` |
| `externalElasticsearch.existingSecret` | `""` | Secret holding the `elastic` password |
| `valkey.enabled` | `true` | Bundled Valkey with a generated password |
| `externalRedis.existingSecret` | `""` | With `valkey.enabled=false`: a Secret holding the full `redis://` URL |
| `timezone` | `UTC` | Schedules run in this zone |
| `settings` | `{}` | More TubeArchivist settings as environment variables |
| `ingress.*` | off | TubeArchivist has no TLS listener: terminate TLS here |

TubeArchivist runs one replica (one media volume, one set of Celery workers), replaced with the Recreate strategy.
`TA_AUTO_UPDATE_YTDLP` has no effect: the image has no pip, so yt-dlp updates arrive with image releases.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/tubearchivist \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
