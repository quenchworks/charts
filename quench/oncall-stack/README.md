# Quenchworks oncall-stack

Alerts that page the person on call. No paid SMS service: the page goes to the free ntfy app. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [Prometheus](https://github.com/prometheus/prometheus) | measures, and finds the problem |
| [Alertmanager](https://github.com/prometheus/alertmanager) | passes each alert on |
| [GoAlert](https://github.com/target/goalert) | knows who is on call, notifies them, and escalates if nobody answers |
| [ntfy](https://github.com/binwiederhier/ntfy) | sends the page to the phone |
| PostgreSQL | GoAlert's database |

## Install

```sh
helm install oncall oci://ghcr.io/quenchworks/charts/oncall-stack -n oncall --create-namespace \
  --set goalert.publicUrl=https://oncall.example.com \
  --set-json 'ntfy.extraEnvVars=[{"name":"NTFY_BASE_URL","value":"https://ntfy.example.com"}]'
```

Both addresses need an Ingress: set `goalert.ingress` and `ntfy.ingress`. GoAlert lets people sign in only from
`goalert.publicUrl`. Without these two options you can try the stack on your own computer with `kubectl port-forward`.

A Job makes a service in GoAlert, puts the administrator on call and connects Alertmanager to it. It runs again on every
upgrade and changes only what is missing. Install the stack once per namespace: some of its names are fixed.

## Get the first page

Nobody is paged until a person adds their phone. The install notes print the commands for the password and the address:

1. In the ntfy app, add your server, log in as `oncall` and subscribe to the topic `oncall`.
2. In GoAlert, open your profile and make a contact method of the type Webhook with the address from the notes.
3. Enter the code that arrives on the phone, and add a notification rule.

More people on call: make their accounts in GoAlert and add them to the escalation policy or to a schedule. The topic
`oncall` is shared, so each person sees every page. To separate them, add topics and logins to ntfy.

## Your own alerts

```yaml
ruleGroups:
  - name: disk
    rules:
      - alert: DiskAlmostFull
        expr: node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.1
        for: 15m
        annotations:
          summary: "Disk almost full on {{ $labels.instance }}"
```

- **Keep changing numbers out of `summary`.** GoAlert closes an alert by its title. If the title has `{{ $value }}` in it,
  the message that it is over has another title, and the alert stays open.
- If you delete a rule while its alert is firing and Alertmanager restarts at the same time, close that alert in GoAlert
  by hand: Alertmanager keeps alerts in memory and can no longer report the end of it.
- Prometheus reads rules when it starts. After a change, run
  `kubectl rollout restart statefulset/<release>-prometheus`.
- To measure more, set `prometheus.config.prometheusYaml`. Copy the block from `values.yaml` and add your targets: the
  parts about rules and Alertmanager have to stay.

Two alerts are always there. `TargetDown` pages when a target has not answered for two minutes. `Watchdog` always fires
and pages nobody: it tells GoAlert that Prometheus and Alertmanager still work.

## When the monitoring itself fails

GoAlert pages when it has heard nothing from Alertmanager for `service.silentAfter` minutes. If only Prometheus stops,
Alertmanager keeps reporting its last alerts for up to about four minutes, so the page comes that much later.

If the whole cluster is down, this stack is down with it. Watch GoAlert's address from outside the cluster too.

## Good to know

- ntfy has two logins. `goalert` may only publish and `oncall` may only read, so no one else can send or read pages.
- The address for GoAlert contains a login for ntfy. Treat it like a password.
- GoAlert may send webhooks only to ntfy. To allow more, change the allowed addresses in its admin settings.
- The iOS app gets pages quickly only if your server also contacts ntfy.sh: see `upstream-base-url` in the ntfy docs.
- Back up PostgreSQL: it has the people, schedules and alerts. Keep GoAlert's encryption key with it, in the Secret
  `<release>-goalert`.

## Values

| Value | Default | Meaning |
|---|---|---|
| `ruleGroups` | `[]` | your alert rules |
| `service.name` | `Cluster` | the service in GoAlert |
| `service.escalateAfter` | `5` | minutes before an alert that nobody takes is sent again |
| `service.silentAfter` | `15` | minutes without a sign of life before GoAlert pages; 5 or more |
| `goalert.publicUrl` | `http://localhost:8081` | GoAlert's address in the browser |
| `ntfy.enabled` | `true` | pages to the phone |
| `ntfy.extraEnvVars` | `NTFY_BASE_URL` | ntfy's address for the phone |
| `prometheus.persistence.size` | `16Gi` | the volume for measurements |
| `goalert.postgresql.primary.persistence.size` | `8Gi` | the volume for the database |
| `prometheus.*`, `alertmanager.*`, `goalert.*`, `ntfy.*` | | every value of that component's own chart |

`service.*` is read when the service is made. Change it in GoAlert afterwards.

## Release gate

On a kind cluster, the test adds a phone as described above, with the code that arrives in ntfy. Then an alert rule in
Prometheus has to open an alert in GoAlert and send an urgent page to the topic. GoAlert has to refuse alerts without the
key, and ntfy has to refuse to show or take pages without the right login. All pods restart, the chart is upgraded without
the rule, and the alert closes. Last, Alertmanager is stopped, and GoAlert has to page about the silence.
