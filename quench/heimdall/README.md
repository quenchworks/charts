# Quenchworks Heimdall

Hardened [Heimdall](https://github.com/linuxserver/Heimdall): an application dashboard, a start page of links and
live tiles for the services you run, with per-user pages. The image runs the release on Wolfi php-8.5-fpm and
QuenchWorks' nginx, with Laravel and Symfony raised to their fixed patch releases and the app-list download
checking TLS; it runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install home oci://ghcr.io/quenchworks/charts/heimdall
kubectl get secret home-heimdall -o jsonpath='{.data.admin-password}' | base64 -d
```

The first start migrates the SQLite database, downloads the list of supported apps once (outbound HTTPS to the
Heimdall app source), and gives the admin user the generated password, so the dashboard asks for it. Turn on
"Public front" for a user to show their dashboard without signing in.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `adminPassword` | generated | The admin password, set on the first start while the admin has none |
| `appKey.value` / `appKey.existingSecret` | generated | Laravel's APP_KEY (32 characters), kept across upgrades |
| `appURL` | empty | The public URL behind a proxy on another host |
| `settings` | `{}` | More environment variables (TZ, AUTH_ROLES_ENABLE, ...) |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | Uploaded icons, sessions, logs and the SQLite database |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/heimdall \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
