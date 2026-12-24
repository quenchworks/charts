# Quenchworks Enclosed

Hardened [Enclosed](https://github.com/CorentinTh/enclosed): send notes and files that the browser encrypts before
upload, with an expiry, an optional password and burn-after-reading. The server stores only ciphertext; the key
travels in the link's fragment and never reaches it. The image builds the client and the bundled Node server from
the release tag with the vulnerable bundled libraries raised in the lockfile, runs as uid 1001 on a read-only root
filesystem, and is CVE-gated at build, cosign-signed and pinned by digest.

The chart keeps notes on a volume, generates the sign-in token secret (upstream's default is `change-me`) and keeps
it across upgrades.

## Install

```bash
helm install enclosed oci://ghcr.io/quenchworks/charts/enclosed -n enclosed --create-namespace
```

Put an ingress with TLS in front: browsers allow the WebCrypto API only on https (or localhost).

To require a sign-in for creating notes (reading still needs only the link):

```bash
HASH=$(htpasswd -bnBC 10 "" 'your-password' | cut -d: -f2)
helm upgrade enclosed oci://ghcr.io/quenchworks/charts/enclosed -n enclosed --reset-then-reuse-values \
  --set "auth.users[0]=you@example.com:$HASH"
```

## Configuration

| Value | Default | Notes |
|---|---|---|
| `auth.users` | `[]` | `email:bcrypt-hash` entries; any entry turns the sign-in on |
| `auth.jwtSecret` | `""` | Signs sign-in tokens; empty generates one into the Secret |
| `auth.existingSecret` | `""` | A Secret with `jwt-secret` and `users` (comma-separated) |
| `settings` | `{}` | More settings as environment variables (`PUBLIC_DEFAULT_NOTE_TTL_SECONDS`, `NOTES_MAX_ENCRYPTED_PAYLOAD_LENGTH`) |
| `persistence.size` | `1Gi` | The encrypted notes, in `/app/.data` |

Enclosed runs one replica: notes are files on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/enclosed \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
