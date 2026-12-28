# Quenchworks karma

Hardened [karma](https://github.com/prymitive/karma), a dashboard for Prometheus Alertmanager that groups, filters
and silences alerts from one or many Alertmanagers in one view. CVE-gated, cosign-signed and pinned by digest. The
image is built from source: the React UI with npm, embedded in a static Go binary, with no shell, running as uid
1001 on a read-only root filesystem.

## Install

Point it at your Alertmanagers:

```bash
helm install karma oci://ghcr.io/quenchworks/charts/karma \
  --set 'config.alertmanager.servers[0].name=prod' \
  --set 'config.alertmanager.servers[0].uri=http://alertmanager.monitoring:9093' \
  --set 'config.alertmanager.servers[0].proxy=true'
kubectl port-forward svc/karma-karma 8080
```

Or run it with this catalog's Alertmanager next to it:

```bash
helm install karma oci://ghcr.io/quenchworks/charts/karma --set alertmanager.enabled=true
```

The chart refuses to render with no Alertmanager at all.

## Configuration

`config` is karma's own config file, rendered to `/etc/karma/karma.yaml`. Every key in karma's
[CONFIGURATION.md](https://github.com/prymitive/karma/blob/main/docs/CONFIGURATION.md) works there: filters, label
colors, silence ACLs, authentication.

| Key | Default | Description |
|---|---|---|
| `config.alertmanager.servers` | `[]` | The Alertmanagers to read (`name`, `uri`, `proxy`, ...) |
| `config.alertmanager.interval` | `1m` | How often karma polls them |
| `alertmanager.enabled` | `false` | Bundle this catalog's Alertmanager and add it as `default` |
| `replicaCount` | `1` | karma keeps no state: scale out freely |
| `service.port` | `8080` | HTTP Service port |
| `ingress.enabled` | `false` | An Ingress in front of the Service |

karma has no login by default: anyone who reaches it can see alerts and create silences. Keep it behind the
NetworkPolicy, or set `config.authentication`.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/karma \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
