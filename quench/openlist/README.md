# Quenchworks OpenList

Hardened [OpenList](https://github.com/OpenListTeam/OpenList): one file browser and WebDAV server over local disks, S3 and many cloud
storage services, with sharing, previews and accounts. The image is one binary built from source with its web app embedded. It runs as
uid 1001, is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install files oci://ghcr.io/quenchworks/charts/openlist -n files --create-namespace \
  --set appURL=https://files.example.com
kubectl get secret -n files files-openlist -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `files-openlist` on port 5244, and sign in as `admin` with that password.

**Then add a storage.** A new OpenList is empty. For the volume of this chart: Manage, Storages, Add, driver `Local`, root folder `/files`,
and a mount path of your choice. S3 and the cloud services are in the same list.

**The setup page is closed.** In OpenList itself the first visitor sets it up and becomes the admin. This chart makes the admin before
the server takes its first request, and the image has no setup call.

## WebDAV

`https://files.example.com/dav/` with the name and password of an account. A new account, `admin` too, can read
at most. To write, switch on "WebDAV manage" for it under Manage, Users.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `appURL` | `""` | The address people open, also with a path (`https://example.com/files`) |
| `admin.password` | generated | The password of `admin`, read once |
| `trustedProxies` | `[]` | Proxies whose `X-Forwarded-For` counts. Empty: private networks |
| `settings` | `{}` | More environment variables: `OPENLIST_*` |
| `extraEnvVarsSecret` | `""` | A Secret with the variables that nobody should read, such as `OPENLIST_DB_PASS` |
| `persistence.size` | `2Gi` | Settings, SQLite database, search index, uploads on their way |
| `files.enabled`, `files.size`, `files.existingClaim` | `true`, `10Gi`, `""` | The volume for your own files at `/files` |
| `tls.enabled` | `false` | HTTPS on 5244 (existing Secret, cert-manager or a Helm-made CA) |

OpenList keeps an upload on the data volume until it is complete, so give `persistence.size` room for your largest files.

## Behind a proxy

After five wrong passwords OpenList locks the client's address for five minutes. It learns that address from `X-Forwarded-For`, and the
original believes the header of every client, so a new address in it gives five more tries. This image believes only proxies in private
networks. If yours has a public address, or your Pods use `100.64.0.0/10`, name it: `trustedProxies: ["100.64.0.0/10"]`.

## PostgreSQL or MySQL

SQLite on the volume is the default. For a database server, make a Secret with the key `OPENLIST_DB_PASS` and set:

```yaml
settings:
  OPENLIST_DB_TYPE: postgres   # or mysql
  OPENLIST_DB_HOST: postgresql
  OPENLIST_DB_PORT: "5432"
  OPENLIST_DB_USER: openlist
  OPENLIST_DB_NAME: files
  OPENLIST_DB_SSL_MODE: disable
extraEnvVarsSecret: openlist-db
```

Every image is tested on SQLite and PostgreSQL. Choose before you start: the chart does not move data between databases.

## Uninstall

`helm uninstall` leaves both volumes and the Secret in place, so a new install under the same name goes on with the old data.

## Not included

- **ffmpeg** is not in the image: no thumbnails of videos and no transcoding. Pictures have thumbnails.
- **aria2** is not in the image: downloads by link use OpenList's own downloader.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/openlist \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
