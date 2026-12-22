# Quenchworks Jotty

Hardened [Jotty](https://github.com/fccview/jotty): self-hosted checklists, Kanban boards and Markdown notes,
stored as plain files instead of a database, with sharing, an API and optional OIDC sign-in. The image builds
the release from source on Wolfi nodejs-24 with upstream's dependency pins raised past their open CVEs; it runs
as uid 1001 with a read-only root, and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install notes oci://ghcr.io/quenchworks/charts/jotty --set settings.APP_URL=https://notes.example.com
kubectl port-forward svc/notes-jotty 3000:3000
```

Open it and create the first user on the setup page: that account is the admin.

Jotty stores local passwords as unsalted SHA-256 hashes (upstream's design). Use long, unique passwords, or
sign in through your identity provider (`SSO_MODE=oidc` and the `OIDC_*` settings) instead.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `settings` | `TZ: UTC`, `STOP_CHECK_UPDATES: "true"` | Jotty's environment: APP_URL, DEFAULT_LOCALE, SSO_MODE, OIDC_ISSUER, OIDC_CLIENT_ID. Secrets (OIDC_CLIENT_SECRET) through `extraEnvVarsSecret` |
| `persistence.size` | `2Gi` | `/var/lib/jotty`: notes, checklists, users, admin settings, themes and the history repository |
| `tls.enabled` | `false` | A caddy sidecar serves HTTPS on 8443 (Service port 443) with an existing Secret, cert-manager or a Helm-made CA |

One replica per volume: Jotty keeps everything as files there.

## Upgrading to 1.2 (Jotty 1.32)

Usernames are checked more strictly. An account with a backslash in its name (such as
`DOMAIN\john`), or a name that starts with a dot, no longer sees its notes and checklists
after the upgrade. Rename those accounts first.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/jotty \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
