# Quenchworks ingress-health-stack

Your visitors get an error page, and you hear it from them. The gateway in front of your apps already counts every answer:
this stack reads those counts, tells you which site fails, is slow or has lost its visitors, and lists every site on one
dashboard. It finds the gateways by itself. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | finds the gateway Pods, reads their counts and spots the trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install sites oci://ghcr.io/quenchworks/charts/ingress-health-stack -n ingress-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [gateway, gateway_namespace]
      repeat_interval: 24h
    # a gateway that is gone, or does not count, explains why its sites are silent
    inhibit_rules:
      - source_matchers: ['alertname =~ "GatewayDown|GatewayGone|RequestsNotCounted"']
        target_matchers: ['alertname = "SiteSilent"']
        equal: [gateway, gateway_namespace]
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#sites"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## Which gateways it finds

It looks in every namespace, and works with our charts and with upstream's:

| Gateway | Turn its counts on | A site is |
|---|---|---|
| ingress-nginx | `controller.metrics.enabled=true` | a host |
| Traefik | our chart: `metrics.enabled=true`. Upstream's chart: also add the argument `--metrics.prometheus.addRoutersLabels=true` | a router, which is one rule of an Ingress |
| Envoy Gateway | on by default | a listener of a Gateway: its namespace, name and port |

For Envoy Gateway, give a site its own listener port if you want to see it on its own: Envoy counts the errors that it
answers itself only per port.

## The alerts

| Alert | When |
|---|---|
| `SiteFailing` | 5% of the answers of a site (`alerts.errorPercent`) are 5xx errors, and at least 10 came in 5 minutes |
| `SiteSlow` | one answer in 20 takes longer than 2 seconds (`alerts.slowSeconds`) |
| `SiteSilent` | a site that had 30 requests per minute gets none for 10 minutes: DNS, the certificate or the load balancer may be broken |
| `GatewayDown` | a gateway Pod does not answer |
| `GatewayGone` | a gateway has no Pod left |
| `ConfigRefused` | nginx refuses its new configuration, so no change to an Ingress takes effect |
| `RequestsNotCounted` | ingress-nginx runs with its metrics off, so its sites are not watched |
| `NoGatewayFound` | no gateway was found at all |

The limits are under `alerts`. Prometheus picks up a changed limit or rule by itself, without a restart. Add your own rules
under `ruleGroups`. To leave out a site that is slow or quiet on purpose, name it as the dashboard shows it:

```yaml
alerts:
  ignoreSites: ["reports\\.example\\.com", "default-batch-.*"]
```

## What it cannot see

- **Requests that never arrive.** If DNS or the load balancer is broken, only `SiteSilent` notices, and only on a site
  with enough visitors. For the others, also test from outside, for example with the
  [blackbox-exporter](https://quench-works.com/charts/blackbox-exporter/).
- **A Traefik site whose app has no Pod left:** Traefik then drops the route and answers 404, which is no 5xx error. Start
  it with `--providers.kubernetesingress.allowemptyservices=true` (our chart: `extraArgs`) and it answers 503.
- **Errors on a page that answers 200,** and 4xx answers, which every site has.
- **TCP and UDP routes.** Only HTTP is counted.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Access

The stack may list Pods in every namespace, and nothing else. It cannot read Secrets. A password written directly into the
environment of a Pod is part of that Pod, so the stack's ServiceAccount could read it there: keep passwords in Secrets.
