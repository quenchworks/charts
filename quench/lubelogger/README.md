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

Sign in as `admin` with the generated password:

```bash
kubectl get secret -n lubelogger lubelogger -o jsonpath='{.data.password}' | base64 -d
```

This login wins over the one in LubeLogger's settings. To change the password, set `auth.password`.

**Upgrading from a chart before 1.1:** nothing changes. If you made a login in LubeLogger, it stays. If you did not,
LubeLogger is still open to everybody who reaches it: set `auth.password`. Tools that render the chart without asking
the cluster, such as Argo CD, cannot tell an upgrade from an install: set `auth.password`, `auth.existingSecret` or
`auth.enabled: false` there.

## Configuration

| Value | Default | Notes |
|---|---|---|
| `auth.enabled` | `true` | The login of the root user comes from the chart |
| `auth.username` / `auth.password` | `admin` / generated | The login, in the Secret `<fullname>` |
| `auth.existingSecret` | `""` | Your own Secret with `EnableAuth` (`true`), `UserNameHash` and `UserPasswordHash` (SHA-256, hex) |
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
