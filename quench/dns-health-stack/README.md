# Quenchworks dns-health-stack

When the DNS inside a cluster fails, every app looks broken at once, and none of them says why. This stack asks every DNS Pod
and the DNS Service real questions, twice a minute, and tells you what is wrong. **It works while the DNS of the cluster is
down:** it finds its own parts by IP, and Alertmanager resolves your receiver with the DNS of the node. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [blackbox exporter](https://github.com/prometheus/blackbox_exporter) | asks the questions |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the DNS Pods, reads the numbers of CoreDNS and spots the trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## Install

```sh
helm install dns oci://ghcr.io/quenchworks/charts/dns-health-stack -n dns-watch --create-namespace -f values.yaml
```

**Nobody is told until you add a receiver.** For example, a Slack channel in `values.yaml`:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_wait: 10s
      repeat_interval: 4h
    # one cause, one message
    inhibit_rules:
      - source_matchers: ['alertname = "ClusterDnsDown"']
        target_matchers: ['alertname =~ "DnsPodBroken|OutsideNamesFail|DnsSlow|DnsErrors"']
      - source_matchers: ['alertname = "OutsideNamesFail"']
        target_matchers: ['alertname = "DnsErrors"']
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#cluster"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). **The receiver must be
outside the cluster.** For a Service inside it, set `alertmanager.dnsPolicy: ClusterFirst`, but then no message leaves while
DNS is down. Install the stack once per namespace: some of its names are fixed.

## The alerts

| Alert | When |
|---|---|
| `ClusterDnsDown` | the DNS Service does not answer: no app can find another one by its name |
| `DnsPodBroken` | one DNS Pod does not answer, so a part of all lookups fails: random trouble in every app |
| `OutsideNamesFail` | names in the cluster work, but `outsideName` does not: the DNS servers behind the cluster are the problem |
| `DnsSlow` | a DNS Pod needs more than 200 ms for a name in the cluster (`alerts.slowMilliseconds`) |
| `DnsErrors` | 5% of the answers of CoreDNS are errors (`alerts.errorPercent`), for example because the DNS of your company fails |
| `DnsConfigRefused` | CoreDNS refuses a changed Corefile. It runs on with the old one, but will not start again |
| `NoDnsFound` | no DNS Service was found |

Prometheus picks up a changed limit or rule by itself, without a restart. Add your own rules under `ruleGroups`.

## Settings

- **`clusterDomain`**, if your cluster does not use `cluster.local`.
- **`outsideName`** is `kubernetes.io`. Take a name that matters to you. Leave it empty if the cluster has no internet.

## Which DNS servers it finds

Those in `kube-system` with the label `k8s-app: kube-dns` and a port named `dns`. That is CoreDNS as kubeadm installs it, and
many other distributions keep the same label. `DnsErrors`, `DnsConfigRefused` and the request numbers need the metrics port
of CoreDNS. The other alerts work without it. If nothing is found, `NoDnsFound` tells you.

## What it cannot see

- **The way from the other nodes.** The questions come from the node that Prometheus runs on. If only one node cannot reach
  DNS, no alert goes out.
- **A cache on each node** (NodeLocal DNSCache). Its Pods are not asked.
- **A node without DNS of its own.** Then no message can leave. Watch the cluster from outside as well.

## Access

The stack may list the Pods and Services in `kube-system` and the Pods in its own namespace, and nothing else. It cannot read
Secrets.
