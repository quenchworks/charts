# Quenchworks Yamtrack

Hardened [Yamtrack](https://github.com/FuzzyGrim/Yamtrack): a self-hosted tracker for the movies, shows, anime, manga,
games and books you watch and read, with imports from Trakt, MyAnimeList, AniList and others. The image installs
upstream's locked Python dependencies on Wolfi Python 3.13, raises the ones with published fixes (Django, Pillow,
soupsieve and others) to their fixed releases, and builds psycopg from source against Wolfi's libpq. nginx, gunicorn,
the Celery worker and Celery beat run under supervisord as uid 1001 on a read-only root filesystem. The image is
CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod on the bundled QuenchWorks PostgreSQL and Valkey. The image migrates the database at start.
Yamtrack's `SECRET` is generated and kept across upgrades; the image refuses to start without one, because upstream
would otherwise fall back to a key published in its source.

## Install

```bash
helm install media oci://ghcr.io/quenchworks/charts/yamtrack \
  --set settings.URLS=https://media.example.com --set settings.CSRF=https://media.example.com \
  --set ingress.enabled=true --set 'ingress.hosts[0].host=media.example.com' \
  --set 'ingress.tls[0].hosts[0]=media.example.com' --set 'ingress.tls[0].secretName=media-tls'
```

Open `/accounts/signup/` and create your account. Sign-up is open to anyone who reaches Yamtrack until you close it:

```bash
helm upgrade media oci://ghcr.io/quenchworks/charts/yamtrack --reset-then-reuse-values --set-string settings.REGISTRATION=False
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `secret.existingSecret` | `""` | A Secret with `secret-key` instead of a generated one |
| `postgresql.enabled` | `true` | The bundled PostgreSQL; or `externalDatabase.*`; with neither, SQLite on the data volume |
| `valkey.enabled` | `true` | The bundled Valkey (Celery broker and cache); or `externalRedis.existingSecret` with a `redis://` URL |
| `persistence.size` | `2Gi` | The data volume (the SQLite database when no PostgreSQL is used) |
| `settings` | `{}` | More Yamtrack variables: `URLS` and `CSRF` (needed behind an Ingress), `REGISTRATION`, `TZ`, `TMDB_API`, `MAL_API`, `IGDB_ID` / `IGDB_SECRET` |
| `ingress.*` | off | Yamtrack has no TLS listener: terminate TLS at the Ingress |

## Upgrading to Yamtrack 0.27

- **You shared your calendar link?** Click Regenerate under Settings, Integrations. The old link contains the token that your
  webhooks use too. Then update the calendar and the webhook addresses.
- **You send notifications to a server in your own network,** such as ntfy or Gotify? They are blocked now. Allow the host:
  `settings.NOTIFICATION_ALLOWED_HOSTS: "ntfy,192.168.1.10"`.
- **You import from Trakt by username or sign-in?** You need your own Trakt client ID in `settings.TRAKT_API`. Importing the
  file that Trakt exports works without one.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/yamtrack \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
