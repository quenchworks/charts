# Quenchworks Scrutiny

Hardened [Scrutiny](https://github.com/AnalogJ/scrutiny): a hard-drive health dashboard built on S.M.A.R.T. data,
with a web UI, an API and notifications for failing disks. The image builds the release tag like upstream's
Makefile: static Go binaries for the web server and the collector (CGO off, `static netgo` tags) and the Angular
frontend shipped as static files, with smartmontools from Wolfi. It runs as uid 1001 on a read-only root
filesystem. The image is CVE-gated at build, cosign-signed and pinned by digest.

The chart runs the web server on the bundled QuenchWorks InfluxDB 2. Scrutiny reads that chart's generated admin
token, org and bucket, and makes its weekly, monthly and yearly buckets itself. Settings and the device list are
kept in SQLite on a volume.

**Scrutiny has no sign-in.** Anyone who reaches the Service can read every disk's health and change settings. The
chart's NetworkPolicy is on by default; put authentication in front of any Ingress.

## Install

```bash
helm install disks oci://ghcr.io/quenchworks/charts/scrutiny
kubectl port-forward svc/disks-scrutiny 8080:8080   # then open http://localhost:8080/web/
```

## Collecting disk data

The dashboard fills when a collector posts S.M.A.R.T. data. The collector is in the same image, at
`/opt/scrutiny/bin/scrutiny-collector-metrics`. It runs once and exits, so run it on a schedule on each host with
disks (upstream uses cron), with access to the disks (privileged, `/dev` mounted):

```bash
scrutiny-collector-metrics run --api-endpoint http://<scrutiny-service>:8080
```

The chart does not run collectors: the image has no shell or cron to repeat them inside a pod.

## Values

| Key | Default | Meaning |
|---|---|---|
| `influxdb.enabled` | `true` | The bundled InfluxDB 2 (QuenchWorks `influxdb` chart) |
| `influxdb.auth.org`, `influxdb.auth.bucket` | `scrutiny`, `metrics` | The org and bucket InfluxDB sets up and Scrutiny uses |
| `influxdb.auth.existingSecret` | `""` | A Secret for InfluxDB's password and token instead of a generated one |
| `externalInfluxdb.*` | empty | An InfluxDB 2 of your own when `influxdb.enabled` is false; the token in `existingSecret` needs bucket-create rights |
| `persistence.*` | 1Gi | SQLite settings and the device list |
| `settings` | `{}` | More Scrutiny variables, e.g. `SCRUTINY_NOTIFY_URLS` (Shoutrrr URLs) or `SCRUTINY_LOG_LEVEL` |
| `ingress.*` | off | Scrutiny has no TLS listener and no sign-in: terminate TLS and authenticate at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/scrutiny \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
