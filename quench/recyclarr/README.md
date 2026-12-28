# Quenchworks Recyclarr

Hardened [Recyclarr](https://github.com/recyclarr/recyclarr): syncs TRaSH Guides quality profiles, custom formats and
naming into Sonarr and Radarr on a schedule. The image runs the Recyclarr server (API on 7982, `/livez` and `/readyz`
on 7983) with the `recyclarr` CLI beside it, built from source on Wolfi's .NET 11 SDK and run on the ASP.NET Core
runtime, as uid 1001 on a read-only root filesystem, CVE-gated at build, cosign-signed and pinned by digest.

The chart runs one pod with the cloned guide repositories and state on a volume at `/config`. The server API key
comes from a Secret (40 random characters generated once); the server refuses to start without one.

## Install

```yaml
# values.yaml
config: |
  sonarr:
    main:
      base_url: http://sonarr:8989
      api_key: !env_var SONARR_API_KEY
extraEnvVarsSecret: recyclarr-keys   # holds SONARR_API_KEY
```

```bash
helm install recyclarr oci://ghcr.io/quenchworks/charts/recyclarr -f values.yaml
kubectl exec deploy/recyclarr-recyclarr -- recyclarr sync --preview
```

## Values

| Key | Default | Meaning |
|---|---|---|
| `config` | empty | recyclarr.yml, mounted read-only at /config/recyclarr.yml |
| `auth.apiKey` | random | The server API key; `auth.existingSecret` holds your own |
| `extraEnvVarsSecret` | none | The instance API keys for `!env_var` |
| `persistence.*` | 1Gi | Cloned guides, state and logs |
| `timezone` | `UTC` | TZ for the logs and the schedule |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/recyclarr \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
