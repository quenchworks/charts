# Quenchworks Immich

Hardened [Immich](https://github.com/immich-app/immich): a self-hosted photo and video library with mobile
backup, albums, sharing and search. The image builds the server, the web app and the CLI from source, with
LibRaw and libvips compiled in for HEIC, JPEG XL, RAW and colour-managed thumbnails; it runs as uid 1001 and is
CVE-gated at build, cosign-signed and pinned by digest.

The chart runs the server on the bundled QuenchWorks PostgreSQL (with pgvector) and Valkey, with one volume for
the library. Database migrations run at start.

Machine learning (smart search, face recognition, OCR) runs as a second Deployment on CPU, reachable only from
the server. Its models download from Hugging Face on first use into a 10Gi cache volume.
`machineLearning.enabled=false` leaves it out and turns the features off in the server.

## Install

```bash
helm install photos oci://ghcr.io/quenchworks/charts/immich \
  --set persistence.size=200Gi \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=photos.example.com' \
  --set 'ingress.tls[0].hosts[0]=photos.example.com' --set 'ingress.tls[0].secretName=photos-tls'
```

Open it and create your account: the first one becomes the administrator. The mobile apps connect to the same
URL. Uploads are large, so raise your ingress controller's request body limit.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `persistence.size` | `50Gi` | The library volume: originals, thumbnails, encoded videos, backups |
| `persistence.existingClaim` | `""` | Use your own PersistentVolumeClaim |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*` (it needs pgvector, cube and earthdistance) |
| `valkey.enabled` | `true` | The bundled Valkey; or `externalRedis.*` |
| `settings` | `{}` | More environment variables (`TZ`, `IMMICH_LOG_LEVEL`, `IMMICH_TRUSTED_PROXIES`) |
| `machineLearning.enabled` | `true` | Run the machine learning service |
| `machineLearning.persistence.size` | `10Gi` | Model cache volume |
| `machineLearning.resources` | 512Mi to 4Gi | The models load into memory on first use |
| `machineLearning.settings` | `{}` | ML environment variables, e.g. `MACHINE_LEARNING_MODEL_TTL` |
| `ingress.*` | off | Immich has no TLS listener: terminate TLS at the Ingress |

The library volume is ReadWriteOnce, so the chart runs one replica and upgrades with the Recreate strategy.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/immich-server \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
