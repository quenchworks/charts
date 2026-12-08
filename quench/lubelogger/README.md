# Quenchworks LubeLogger

Hardened [LubeLogger](https://github.com/hargata/lubelog): records service, repairs, fuel, taxes, reminders and
attachments for a household's vehicles, with charts and an API. The image builds it from the release tag with
dotnet publish (self-contained, on Microsoft's official .NET SDK), replaces the vulnerable jquery-validation it
bundles, runs as uid 1001 on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by
digest.

The chart keeps the LiteDB database, uploads, settings and the ASP.NET data-protection keys on one volume, or
points LubeLogger at an external PostgreSQL.

## Install

```bash
helm install lubelogger oci://ghcr.io/quenchworks/charts/lubelogger -n lubelogger --create-namespace
```

Sign-in is off at first, as upstream ships it. Open LubeLogger and turn it on under Settings > Enable
Authentication, which creates the root user; until then anyone who reaches it can change every record.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `externalDatabase.existingSecret` | `""` | A Secret with key `connection` (an Npgsql connection string): PostgreSQL instead of LiteDB |
| `settings` | `{}` | More settings as environment variables (`LUBELOGGER_LOCALE_OVERRIDE`, `DisableRegistration`) |
| `persistence.size` | `2Gi` | `/App/data`: database, uploads, settings, keys |

LubeLogger runs one replica: the LiteDB file and uploads are on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/lubelogger \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
