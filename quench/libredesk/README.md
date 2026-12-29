# Quenchworks Libredesk

Hardened [Libredesk](https://github.com/abhinavxd/libredesk), a self-hosted customer support desk: shared e-mail inboxes, live chat for
your website, automations, macros and a help center. The image is one Go binary built from source with its web app packed in. It runs
as uid 1001 on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by digest. PostgreSQL and Valkey come
with the chart.

## Install

```bash
helm install desk oci://ghcr.io/quenchworks/charts/libredesk
kubectl get secret desk-libredesk -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward svc/desk-libredesk 9000
```

Open `http://localhost:9000`, sign in as `System`, and set the root URL in the general settings: links in e-mails and the chat widget
use it. Then add your inboxes. Session cookies are marked secure, so on any other name than `localhost` you need HTTPS.

## Back up the encryption key

Libredesk encrypts the passwords and tokens of your inboxes in the database. The chart makes the key once and keeps it. A database backup without this key does not bring the inboxes' passwords back:

```bash
kubectl get secret desk-libredesk -o jsonpath='{.data.encryption-key}' | base64 -d
```

`encryptionKey.existingSecret` names your own Secret instead. If you render the chart without access to the cluster (`helm template`,
Argo CD), use that and `admin.existingSecret`: the chart cannot look up the key it made before, and would make another.

## Uninstall

`helm uninstall` leaves the database, the uploads and the generated passwords, so a new install under the same name goes on where you
stopped. To delete everything:

```bash
helm uninstall desk
kubectl delete pvc,secret -l app.kubernetes.io/instance=desk
```

## Visitors' addresses

Rate limits and blocked addresses need the visitor's own address, which only your proxy knows. The chart reads it from `X-Real-IP`,
which ingress-nginx and Traefik set themselves. Another proxy may use another header: set `clientIPHeader`, and make sure that the
proxy overwrites it. A visitor who reaches the port directly can write any address there, so close that way:

```yaml
networkPolicy:
  allowExternal: false
  from:
    - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: ingress-nginx } }
```

## How it starts

Two init containers run before the server: `--install --idempotent-install` creates the tables and the first admin in an empty
database, and `--upgrade` applies the migrations of a newer Libredesk. Back up the database before you upgrade.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.password` | generated | Password of `System`, used on an empty database only |
| `encryptionKey.existingSecret` | `""` | Your own Secret with a key of exactly 32 characters |
| `clientIPHeader` | `X-Real-IP` | Header with the visitor's address, written by your proxy |
| `postgresql.enabled` | `true` | Bundled PostgreSQL; `false` and `externalDatabase.*` for your own, with the extension `pg_trgm` available |
| `valkey.enabled` | `true` | Bundled Valkey; `false` and `externalRedis.existingSecret` for your own |
| `settings` | `{}` | More `LIBREDESK_*` variables, two underscores for each dot of the config file |
| `persistence.size` | `5Gi` | Uploads. For S3 set `LIBREDESK_UPLOAD__PROVIDER: s3` and its settings |
| `ingress.enabled` | `false` | Ingress to the HTTP port |
| `networkPolicy.allowExternal`, `networkPolicy.from` | `true`, `[]` | Who may reach the HTTP port |

## Changes to upstream

- The web app uses vue-i18n 11, because version 9 has open advisories. Libredesk's own tests pass with it.
- Uploaded pictures are resized with `disintegration/imaging` 1.6.2, which has no fixed release for CVE-2023-36308. We patch it at
  build time, and the boot test sends the crafted picture through the chat widget. See the [VEX statement](https://quench-works.com/vex/libredesk/).
- The sample config's public encryption key is taken out: without a key of your own the server does not start.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/libredesk \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
