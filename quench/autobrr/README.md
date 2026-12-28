# Quenchworks autobrr

Hardened [autobrr](https://github.com/autobrr/autobrr): release automation that watches IRC announce channels and
RSS feeds, matches releases against filters and sends them to download clients and the *arr apps. The image builds
the release tag, with the web UI built with pnpm and embedded into a static Go binary, and `autobrrctl` beside it.
It runs as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with everything autobrr keeps (config.toml, the SQLite database, logs) on a volume at
`/config`.

## Install

```bash
helm install autobrr oci://ghcr.io/quenchworks/charts/autobrr
kubectl port-forward svc/autobrr-autobrr 7474:7474   # then open http://localhost:7474/
```

**Create the first user right away: until then anyone who reaches the web UI can.** Keep the Service private (the
NetworkPolicy is on by default) until it is done.

## Values

| Key | Default | Meaning |
|---|---|---|
| `timezone` | `UTC` | TZ for the logs and the schedules |
| `persistence.*` | 2Gi | config.toml, the database and logs |
| `ingress.*` | off | Terminate TLS at the Ingress |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/autobrr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
