# Quenchworks Fleetbase

Hardened [Fleetbase](https://github.com/fleetbase/fleetbase), an open-source logistics platform
(orders, fleets, drivers, routing, storefronts), CVE-gated, cosign-signed and pinned by digest. The
API (Laravel on php-fpm and nginx), the Ember console and the SocketCluster server are built from
source on Wolfi and run nonroot.

## Install

```bash
helm install fleetbase oci://ghcr.io/quenchworks/charts/fleetbase
kubectl port-forward svc/fleetbase-fleetbase-api 8000:8000
kubectl port-forward svc/fleetbase-fleetbase-console 4200:4200
kubectl port-forward svc/fleetbase-fleetbase-socket 38000:38000
```

Open `http://localhost:4200` and create the first account: it becomes the administrator. On a first
install the deploy Job creates the databases and runs the migrations, which takes a few minutes; the
queue worker and the scheduler restart until it has finished.

## What runs

| Component | What it is |
|---|---|
| `api` | the API (php-fpm + nginx on 8000), with a volume for `storage/` |
| `queue` | `php artisan queue:work` on the API image |
| `scheduler` | `php artisan schedule:work` on the API image |
| `socket` | the real-time server: WebSocket on 38000, signed publish on 8001 (API pods only) |
| `console` | the web app as static files on 4200, with `fleetbase.config.json` from a ConfigMap |
| `deploy-<revision>` | a Job per install and upgrade: create databases, migrate, seed, permissions |

## Addresses

The browser talks to three addresses: the API, the console and the socket server. Set them in
`urls.*` (the console reads them at runtime, the API uses them for links and CORS). With an ingress,
set `ingress.apiHost`, `ingress.consoleHost` and `ingress.socketHost` and the matching https `urls`,
with `urls.socketSecure: true` and `urls.socketPort: 443`. The socket host needs WebSocket support
on your ingress controller.

## Databases

By default the chart deploys MySQL and Valkey. Fleetbase uses two schemas (`fleetbase` and
`fleetbase_sandbox`) and creates them itself, so it connects to the bundled MySQL as root; the
password is read from the MySQL chart's Secret.

To use your own: `mysql.enabled: false` with `externalDatabase.existingSecret` (a
`mysql://user:password@host:3306/fleetbase` URL under `database-url`; the user needs rights on
`fleetbase` and `fleetbase_sandbox`), and `valkey.enabled: false` with `externalRedis.host` (and
`externalRedis.existingSecret` for a password).

## Keys

The chart generates Laravel's `APP_KEY` and the key that signs API calls to the socket server into
the Secret `<fullname>` and keeps them across upgrades (or takes `appKey`, `socketKey` or
`existingSecret`). Back that Secret up together with MySQL: without `APP_KEY` the encrypted values
in the database cannot be read.

## Files

Uploads go to the API pod's volume by default, which the queue worker does not see. For exports
and imports that run on the queue, set `FILESYSTEM_DRIVER=s3` and the `AWS_*` settings in
`extraEnvVars`.

## Not included

Extensions installed at runtime from the Fleetbase registry are not set up (the image ships the
bundled engines: FleetOps, Storefront, Ledger, and the others in the release). Telemetry to
fleetbase.io is off by default (`telemetry.disabled`).

## Verify the images

```bash
for i in fleetbase-api fleetbase-console fleetbase-socket; do
  cosign verify ghcr.io/quenchworks/images/$i \
    --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com
done
```

## Values

| Key | Default | Description |
|---|---|---|
| `urls.api` / `urls.console` | `http://localhost:8000` / `:4200` | browser addresses |
| `urls.socketHost` / `socketPort` / `socketSecure` | `localhost` / `38000` / `false` | the WebSocket address |
| `appKey` / `socketKey` / `existingSecret` | generated | Laravel key and socket signing key |
| `telemetry.disabled` | `true` | `TELEMETRY_DISABLED` |
| `queue.enabled` / `scheduler.enabled` | `true` | the background workers |
| `socket.authMode` | `enforce` | subscription checks with the API (`enforce`, `log`, `off`) |
| `mysql.enabled` | `true` | bundled MySQL |
| `externalDatabase.existingSecret` / `existingSecretKey` | `""` / `database-url` | external MySQL URL |
| `valkey.enabled` | `true` | bundled Valkey |
| `externalRedis.host` / `existingSecret` | `""` | external Redis |
| `persistence.size` | `5Gi` | the API's `storage/` volume |
| `ingress.enabled` | `false` | one Ingress with a rule per host set |
| `extraEnvVars` | `[]` | more API settings (mail, S3, maps, SMS) |
