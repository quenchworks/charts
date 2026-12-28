# Quenchworks Spoolman

Hardened [Spoolman](https://github.com/Donkie/Spoolman), which keeps track of 3D-printer filament
spools, filaments and vendors, with a web UI and a REST and websocket API that Moonraker, OctoPrint
and Home Assistant use to log filament usage. CVE-gated, cosign-signed and pinned by digest. The image
is built from source (both web clients with npm, the FastAPI app with uv, psycopg2 against Wolfi
libpq) on a nonroot Wolfi base.

## Install

```bash
helm install spoolman oci://ghcr.io/quenchworks/charts/spoolman
kubectl port-forward svc/spoolman-spoolman 8000
```

Spoolman has no login: anyone who reaches the Service can read and change the inventory. Keep it on
a trusted network (the NetworkPolicy limits who reaches the pod when `networkPolicy.allowExternal` is
false), or put an authenticating proxy in front of it. Point Moonraker or OctoPrint at
`http://<release>.<namespace>:8000`.

## Storage and database

`/data` holds the SQLite database, its nightly backups and the logs, on a PersistentVolumeClaim.
One replica with `Recreate`. For PostgreSQL (or `mysql`, `cockroachdb`):

```yaml
settings:
  SPOOLMAN_DB_TYPE: postgres
  SPOOLMAN_DB_HOST: postgres.db
  SPOOLMAN_DB_PORT: "5432"
  SPOOLMAN_DB_NAME: spoolman
  SPOOLMAN_DB_USERNAME: spoolman
extraEnvVarsSecret: spoolman-db   # SPOOLMAN_DB_PASSWORD
```

The daily update check calls the GitHub API, so the chart turns it off
(`SPOOLMAN_UPDATE_CHECK: "FALSE"`). `SPOOLMAN_BASE_PATH` serves the app under a sub-path, and
`SPOOLMAN_ALLOWED_HOSTS` turns on upstream's Host check against DNS rebinding.

At start and then hourly, Spoolman downloads the community filament catalog (SpoolmanDB, about
10,000 filaments) from `https://donkie.github.io/SpoolmanDB/`, so the pod needs egress to it. Point
`EXTERNAL_DB_URL` at a mirror (and `EXTERNAL_DB_NAME` to label it), or set
`EXTERNAL_DB_SYNC_INTERVAL` (seconds) to sync less often.

## TLS

Spoolman serves plain HTTP. With `tls.enabled` a caddy sidecar terminates HTTPS on 8443 (Service port
`service.httpsPort`) and proxies to it over localhost. The certificate comes from
`tls.existingSecret`, else a cert-manager `Certificate`, else a Helm-generated CA (`ca.crt` in the
Secret `<fullname>-tls`).

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/spoolman \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Values

| Key | Default | Description |
|---|---|---|
| `settings` | `TZ`, update check off | Spoolman environment variables (`SPOOLMAN_*`) |
| `extraEnvVarsSecret` | `""` | Secret with `SPOOLMAN_DB_PASSWORD` |
| `persistence.size` | `2Gi` | The data volume |
| `service.port` | `8000` | HTTP Service port |
| `service.httpsPort` | `443` | HTTPS Service port, only with `tls.enabled` |
| `tls.enabled` | `false` | caddy sidecar serves HTTPS on 8443 |
| `tls.existingSecret` | `""` | a `kubernetes.io/tls` Secret to use (1st choice) |
| `tls.certManager.enabled` | `false` | request a cert-manager `Certificate` (2nd choice) |
| `tls.selfSigned.validityDays` | `365` | otherwise Helm generates a CA + certificate |
| `proxy.image.digest` | (pinned) | the TLS sidecar image |
