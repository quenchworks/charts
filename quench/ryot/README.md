# Quenchworks Ryot

Hardened [Ryot](https://github.com/IgnisDa/ryot): tracks books, films, shows, games, podcasts, music and workouts in
one place, with imports from other trackers. The image builds the Rust backend from the release tag with cargo
auditable, the React Router frontend and its email templates from the same tag, and serves both on one
port with upstream's Caddy routes, as upstream's image does. It runs as uid 1001 on a read-only root filesystem, is CVE-gated at build,
cosign-signed and pinned by digest. Upstream's analytics stay off, and no Pro key check calls out.

The chart runs Ryot on the bundled PostgreSQL (or your own), generates the session secret and keeps it across
upgrades.

## Install

```bash
helm install ryot oci://ghcr.io/quenchworks/charts/ryot -n ryot --create-namespace \
  --set frontendUrl=https://ryot.example.com
```

Open it and register: the first account is yours. Then close registration with
`--set settings.USERS_ALLOW_REGISTRATION=false`.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `frontendUrl` | `""` | Public URL (`FRONTEND_URL`) used in links. Empty: the in-cluster Service URL (upstream defaults to its hosted app) |
| `disableTelemetry` | `true` | Keeps the Umami analytics off |
| `secret.existingSecret` | `""` | A Secret with `session-secret` and `admin-access-token` (the backend's admin API token, required) |
| `postgresql.enabled` | `true` | Bundled PostgreSQL; the password comes from the subchart's Secret |
| `externalDatabase.existingSecret` | `""` | A Secret with the full `DATABASE_URL` when the bundled one is off |
| `settings` | `{}` | More settings as environment variables (`SERVER_ADMIN_ACCESS_TOKEN`, `SERVER_OIDC_*`, provider API keys) |

Ryot runs one replica: its backend runs scheduled jobs (calendar updates, imports, notifications) that a second
would repeat. Everything it keeps is in PostgreSQL.

## Upgrade notes

From 10.6 to 10.7:

- If a profile was ever public or you shared an access link, replace your integration API keys, notification tokens
  and webhook addresses: Ryot before 10.7.1 could show them to the people who opened it. Review the access links too.
- Web notifications go to public HTTPS addresses only. For a Gotify, ntfy or Apprise inside your network, set
  `settings.NOTIFICATIONS_ALLOW_PRIVATE_NETWORKS=true`.
- Upload the file again for an import that had not finished.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/ryot \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
