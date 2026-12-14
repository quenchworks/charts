# Quenchworks Pocket ID

Hardened [Pocket ID](https://github.com/pocket-id/pocket-id), a simple OIDC provider whose users
sign in with passkeys only, with an admin UI and API. The image is one CGO-free Go binary built
from source with the SvelteKit frontend embedded, runs as uid 1001 and is CVE-gated at build,
cosign-signed and pinned by digest.

## Install

```bash
helm install id oci://ghcr.io/quenchworks/charts/pocket-id --set appUrl=https://id.example.com
kubectl port-forward svc/id-pocket-id 1411
```

Open `/setup` and register the first admin's passkey. The setup page is open to whoever reaches
it first: the chart ships a ClusterIP Service, so finish setup over the port-forward before you
put an ingress in front of it.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appUrl` | `http(s)://localhost:1411` | `APP_URL`: issuer in every token and the WebAuthn RP ID (a domain); set before the first sign-in |
| `encryptionKey.value` | generated | `ENCRYPTION_KEY` for the stored signing keys, kept in the Secret `<fullname>` |
| `database.existingSecret` | `""` (SQLite) | Secret holding a PostgreSQL `DB_CONNECTION_STRING` (key `database.urlKey`) |
| `tls.enabled` | `false` | Native TLS: HTTPS instead of HTTP on the one port, certificate from a Secret, cert-manager or a generated CA |
| `settings` | `{}` | More Pocket ID env (`TRUST_PROXY`, `STATIC_API_KEY`, SMTP, ...) |

One replica: the data volume is ReadWriteOnce and the Deployment uses Recreate. Back up the
encryption key Secret; without it the stored signing keys are unreadable.

## Upgrading from chart 1.x (Pocket ID 2.x)

Chart 2.x runs Pocket ID 3.x. Read the
[upstream upgrade guide](https://pocket-id.org/docs/setup/upgrade-to-v3) first.

- Back up the data volume, and dump the database if you use PostgreSQL. Going back to
  2.x means restoring that backup.
- Keep `ENCRYPTION_KEY` unchanged. The upgrade uses it to encrypt the stored SMTP and
  LDAP passwords.
- On its first start against a 2.x database, Pocket ID downloads its upgrade tool from
  GitHub, checks it against a built-in checksum and runs it once. The pod needs internet
  access for that start. Until the upgrade finishes, every page answers 503.
- The image already runs as uid 1001 and keeps regenerable files in `/app/data/cache`
  on the data volume, so the volume needs no ownership change.
- The admin API moved under `/api/admin` (`/api/admin/users`, `/api/admin/clients`).
  Update any script or proxy rule that calls it.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/pocket-id \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
