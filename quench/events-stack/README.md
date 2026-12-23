# Quenchworks events-stack

Kubernetes deletes its events after an hour, so by morning nobody can say why a pod failed at night. This stack keeps them.
Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Fluent Bit](https://github.com/fluent/fluent-bit) | reads the events of all namespaces |
| [Loki](https://github.com/grafana/loki) | keeps them for 30 days |
| [Grafana](https://github.com/grafana/grafana) | shows what went wrong, by namespace and object |

## Install

Once per cluster:

```sh
helm install ev oci://ghcr.io/quenchworks/charts/events-stack -n events --create-namespace
```

Then open http://localhost:3000/d/events. The user is `admin`:

```sh
kubectl -n events port-forward svc/ev-grafana 3000:3000
kubectl -n events get secret ev-grafana -o jsonpath='{.data.admin-password}' | base64 -d
```

## Good to know

- **Whoever can sign in to Grafana sees the events of every namespace.** Fluent Bit may read events in the whole cluster, and
  nothing else.
- **It starts with what Kubernetes still has**, usually the last hour. Older events are gone.
- **Not every failure is an event.** When a container is killed for using too much memory, Kubernetes records that in the
  status of the pod, not as an event. [unoom](https://github.com/quenchworks/unoom) finds those.
- **When Loki is down, nothing is lost.** Fluent Bit keeps the events on its own volume, up to 500 MB, and sends them later.
- **It sends no alerts.**
- Loki accepts connections only from its own namespace. That needs a network plugin that enforces NetworkPolicy.
- A second installation in the same cluster fails: the ClusterRole `events-reader` has a fixed name.

## Values

| Value | Default | Meaning |
|---|---|---|
| `loki.extraArgs` | `-store.retention=720h` | how long events are kept. Repeat `-compactor.retention-enabled=true` when you change it |
| `loki.persistence.size` | `8Gi` | the volume for them |
| `position.size` | `1Gi` | the volume of Fluent Bit: how far it has read, and what it has not sent yet |
| `position.storageClass` | the default of the cluster | its storage class |
| `fluent-bit.*`, `loki.*`, `grafana.*` | | every value of that component's own chart |

## Release gate

On a kind cluster: an image that cannot be pulled, which failed before the install, has to be on the dashboard. The test takes
the queries out of the dashboard and asks Grafana: each event has to be counted once, and the two filters have to work. Then
Loki is stopped, more events happen and Fluent Bit is killed; nothing may be lost or counted twice. The events have to stay
after Kubernetes deleted its own copies, and a pod in another namespace must not reach Loki.
