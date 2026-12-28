# zammad

[Zammad](https://zammad.org) is a helpdesk and ticketing system: email, chat, phone and social channels in one queue,
with a knowledge base. This chart runs it on the QuenchWorks image, built from source on Wolfi, CVE-gated, signed
with cosign and pinned by digest, with bundled PostgreSQL and Valkey.

## Install

```sh
helm install zammad oci://ghcr.io/quenchworks/charts/zammad
kubectl port-forward svc/zammad-zammad 8080:8080
```

Open http://127.0.0.1:8080. The setup wizard creates the first admin and sets the system URL.

**The first person who opens the page can do that.** On an address that others can reach, let the chart make the admin
before Zammad starts:

```yaml
admin:
  email: you@example.com
settings:
  fqdn: help.example.com
  http_type: https
```

The password is in the Secret `<release>-zammad-setup`:

```sh
kubectl get secret zammad-zammad-setup -o jsonpath='{.data.admin-password}' | base64 -d
```

An admin that exists already is left alone, so a later change of `admin.*` or of this Secret does not change the account.

## Settings

`settings` takes every Zammad setting by its name and sets it at each start. A setting that is listed there goes back to
that value at the next start, also after a change in the admin pages. An unknown name stops the start, and the log of the
`setup` container says which one. List the names with:

```sh
kubectl exec deploy/zammad-zammad -c railsserver -- bundle exec rails r 'puts Setting.pluck(:name).sort'
```

## How it runs

One pod runs upstream's processes from the same image:

| Container | Command | Role |
|---|---|---|
| `init` (init container) | `zammad-init` | Migrates the database, seeds a new one, syncs translations |
| `railsserver` | `zammad-railsserver` | Rails (puma) on 3000 |
| `websocket` | `zammad-websocket` | Live updates on 6042 |
| `scheduler` | `zammad-scheduler` | Background jobs, email fetching |
| `nginx` | `zammad-nginx` | Serves the assets and proxies to the other two on 8080; the Service points here |

The scheduler must run once, so the Deployment has one replica and rolls out with `Recreate`. Every container runs
as uid 1001 on a read-only root filesystem.

## Values

| Key | Default | Meaning |
|---|---|---|
| `postgresql.enabled` | `true` | Bundled PostgreSQL. Off: set `externalDatabase.*`. |
| `valkey.enabled` | `true` | Bundled Valkey (Redis protocol). Off: set `externalRedis.*`. |
| `elasticsearch.enabled` | `false` | Full-text search on an Elasticsearch or OpenSearch service (`elasticsearch.host`, `.port`, `.schema`). |
| `persistence.*` | `10Gi` | Volume for attachments when Zammad's storage setting is Filesystem (the default keeps them in the database). |
| `resources.<container>` | | Requests and limits per process. |
| `nginx.clientMaxBodySize` | `50M` | Largest upload. |
| `ingress.*` | off | `ingress.host` is required when enabled. |
| `admin.email` | `""` | Makes the first admin before Zammad starts. `admin.password` or `admin.existingSecret`; generated if empty. |
| `settings` | `{}` | Zammad settings by their name, set at every start. |
| `caCertificates.existingSecret` | `""` | A Secret whose `*.crt` keys Zammad trusts next to the public certificate authorities. |
| `extraEnvVars` | `[]` | More of upstream's variables, e.g. `RAILS_TRUSTED_PROXIES`. |

## Verify the image

```sh
cosign verify ghcr.io/quenchworks/images/zammad \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
