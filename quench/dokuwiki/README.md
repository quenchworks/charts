# Quenchworks DokuWiki

Hardened [DokuWiki](https://github.com/dokuwiki/dokuwiki): a wiki that keeps pages as plain text files, no
database. The image runs the release on Wolfi php-8.5-fpm and QuenchWorks' nginx, with the vendored phpseclib
raised to its fixed patch release; it runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned by
digest.

## Install

```bash
helm install wiki oci://ghcr.io/quenchworks/charts/dokuwiki --set admin.email=you@example.com
kubectl get secret wiki-dokuwiki -o jsonpath='{.data.admin-password}' | base64 -d   # sign in as admin
```

The first start writes the site config (ACL on, admin group as superuser, self-registration off), a public-wiki
ACL (everyone reads, signed-in users edit and upload) and the first admin. Pages, media, revisions and the site
config live on the volume; the shipped config defaults, plugins and templates come with the image, so an image
update reaches them. The web installer is removed, and the extension manager cannot install into the read-only
image.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.username`, `admin.email`, `admin.fullname` | `admin`, `admin@example.invalid`, `Admin` | The first admin (first start only; later changes go through the user manager) |
| `admin.password` | generated | The first admin's password, kept in the Secret |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `1Gi` | Pages, media, revisions, caches and site config |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/dokuwiki \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
