# Quenchworks certificate-stack

An expired TLS certificate takes a site down, and automatic renewal can fail without anyone noticing. This stack connects
to your sites, reads the certificate each one really serves, and warns you two weeks before it ends. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [Blackbox exporter](https://github.com/prometheus/blackbox_exporter) | connects to each site and reads its certificate |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the sites, counts the days left |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install certificates oci://ghcr.io/quenchworks/charts/certificate-stack -n certificate-watch --create-namespace -f values.yaml
```

Every host of an Ingress with TLS is checked without any setting. Add everything else in `values.yaml`:

```yaml
sites:
  - example.com            # port 443
  - mail.example.com:993
```

**Nobody is told until you add a receiver.** For example, a Slack channel:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [instance]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#certificates"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `CertificateExpiresSoon` | fewer than `alerts.expiresWithinDays` (14) days are left |
| `CertificateExpired` | it has expired |
| `CertificateNotChecked` | no TLS connection for `alerts.unreachableMinutes` (15) minutes |
| `CertificateMonitoringDown` | the blackbox exporter is down, so no other alert can fire |

It looks at what the site serves, not at the Secret. So it also warns when a new certificate exists but the server still
uses the old one. When a chain is served, the first certificate in it to expire counts.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule, limit or site by itself, without a restart. To
leave a host out, send its alerts to nobody:

```yaml
    route:
      receiver: team
      routes:
        - matchers: ['instance = "old.example.com:443"']
          receiver: nobody
    receivers:
      - name: nobody
```

## What it does not check

- **Whether clients trust the certificate.** A self-signed one, or one for the wrong name, raises no alert.
- **Hosts of the Gateway API, wildcard hosts such as `*.example.com`, and Ingresses whose `tls` section names no host.**
  Add their addresses to `sites`.
- **Ports that start in plain text (STARTTLS),** such as SMTP on port 587.
- **Sites the cluster cannot reach.** The check runs from inside the cluster and uses its DNS.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list the Ingresses of the cluster, and nothing else. It cannot read Secrets. It connects to every host it
finds once a minute.
