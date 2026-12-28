# Quenchworks Karakeep

Hardened [Karakeep](https://github.com/karakeep-app/karakeep): a bookmark-everything app for links, notes and
images, with full-text search, optional AI tagging, RSS feeds and page archiving. The image builds the release tag
from source: the Next.js web app (standalone output), the background workers, the database migrations, and
[monolith](https://github.com/Y2Z/monolith) for full-page archives. It runs as uid 1001 on a read-only root
filesystem. The image is CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod: an init container applies the database migrations, then the web server and the workers
run side by side on one volume that holds the SQLite database (bookmarks, users and the job queue) and the assets.
Full-text search uses the bundled QuenchWorks Meilisearch, with its generated master key.

## Install

```bash
helm install bookmarks oci://ghcr.io/quenchworks/charts/karakeep
kubectl port-forward svc/bookmarks-karakeep 3000:3000   # then open http://localhost:3000 and sign up
```

The first account becomes the admin. Set `settings.DISABLE_SIGNUPS: "true"` once your users have signed up.

Set `url` to the address users open: sign-in checks that requests come from it. Behind an Ingress, that is the
`https://` host.

## What is not in the chart

- **A headless browser.** Without one, pages are crawled over plain HTTP and saved without screenshots. Point
  `settings.BROWSER_WEB_URL` at a Chrome DevTools endpoint to add screenshots and script-rendered pages.
- **AI tagging.** Off until `OPENAI_API_KEY` (through `extraEnvVarsSecret`) or `settings.OLLAMA_BASE_URL` is set.

Full-page archives with monolith are in the image; turn them on with `settings.CRAWLER_FULL_PAGE_ARCHIVE: "true"`.

## Values

| Key | Default | Meaning |
|---|---|---|
| `url` | `http://localhost:3000` | The address users open (`NEXTAUTH_URL`). May hold Helm templates |
| `auth.existingSecret` | `""` | A Secret holding `NEXTAUTH_SECRET` instead of the generated one (kept across upgrades) |
| `meilisearch.enabled` | `true` | The bundled Meilisearch (QuenchWorks `meilisearch` chart) for full-text search |
| `externalMeilisearch.*` | empty | A Meilisearch of your own when `meilisearch.enabled` is false; leave `url` empty for no search |
| `persistence.*` | 10Gi | SQLite and the assets (archives, images, PDFs) |
| `settings` | `{}` | More Karakeep variables, e.g. `DISABLE_SIGNUPS`, `OLLAMA_BASE_URL`, `BROWSER_WEB_URL`, `CRAWLER_FULL_PAGE_ARCHIVE`. The values may hold Helm templates |
| `resources`, `workers.resources` | see values | The web server (and migrations), and the workers |
| `ingress.*` | off | Karakeep has no TLS listener: terminate TLS at the Ingress |

One replica only: SQLite and the volume are ReadWriteOnce, and the job queue lives in the same database.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/karakeep \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
