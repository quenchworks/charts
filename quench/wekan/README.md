# Quenchworks Wekan

Hardened [Wekan](https://github.com/wekan/wekan), open source kanban boards with swimlanes, checklists, labels,
attachments and a REST API. CVE-gated, cosign-signed and pinned by digest. The image is upstream's own glibc Meteor
bundle on Wolfi Node 26, with the bundled Node, Caddy, FerretDB, Mongo tools and qemu taken out, running as uid 1001
on a read-only root filesystem.

The chart runs one Wekan on a bundled standalone MongoDB (or your own) and keeps attachments and avatars on a PVC.

## Install

```bash
helm install wekan oci://ghcr.io/quenchworks/charts/wekan --set rootUrl=https://wekan.example.com
kubectl port-forward svc/wekan-wekan 8080
```

Register the first account in the UI: Wekan makes it the administrator. Then turn off self-registration in the
Admin Panel if strangers can reach the site.

`rootUrl` must match the URL in the browser. Wekan builds every link it sends (invitations, password resets) from it.

## Email

Invitations and password resets need SMTP. Put the connection URL in a Secret and pass it as an environment variable:

```yaml
settings:
  MAIL_FROM: "Wekan <wekan@example.com>"
extraEnvVarsSecret: wekan-smtp   # MAIL_URL=smtps://user:password@smtp.example.com:465/
```

## Database

By default the chart runs the bundled MongoDB subchart and Wekan connects to it as root. For your own MongoDB, put a
`mongodb://` URI with the database name in a Secret:

```yaml
mongodb:
  enabled: false
externalMongodb:
  existingSecret: wekan-mongo
  existingSecretKey: mongodb-uri   # mongodb://wekan:password@mongo.db:27017/wekan
```

## Configuration

| Key | Default | Description |
|---|---|---|
| `rootUrl` | `""` | The URL users reach Wekan at (`ROOT_URL`). Empty: the in-cluster Service URL |
| `mongodb.enabled` | `true` | Bundled standalone MongoDB |
| `externalMongodb.existingSecret` | `""` | A Secret with a `mongodb://` URI (key `mongodb-uri`) when the bundled one is off |
| `persistence.size` | `2Gi` | Attachments and avatars under `/data` |
| `settings` | `{}` | More settings as environment variables (`MAIL_FROM`, `OAUTH2_*`, ...) |
| `service.port` | `8080` | HTTP Service port |
| `ingress.enabled` | `false` | An Ingress in front of the Service |

Wekan runs one replica: attachments live on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/wekan \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
