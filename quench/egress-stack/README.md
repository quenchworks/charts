# Quenchworks egress-stack

See and limit what leaves the cluster. The namespaces that you list can get out only through a proxy, and a dashboard shows
which app called which name and what was refused. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [Smokescreen](https://github.com/stripe/smokescreen) | the proxy: allows the names that you list, always refuses private and in-cluster addresses |
| [Vector](https://github.com/vectordotdev/vector) | reads the proxy's log and names the app behind each request |
| [Loki](https://github.com/grafana/loki) | keeps the log for 30 days |
| [Grafana](https://github.com/grafana/grafana) | shows it, and raises an alert when an app is refused often |

## Install

Closing a namespace needs a network plugin that enforces NetworkPolicy, such as Calico or Cilium. **Without one, apps can still
go around the proxy.**

**1. Look first.** Install it without closing anything, and point an app at the proxy:

```sh
helm install egress oci://ghcr.io/quenchworks/charts/egress-stack -n egress --create-namespace
kubectl -n shop set env deployment/checkout \
  HTTPS_PROXY=http://egress-proxy.egress.svc:4750 HTTP_PROXY=http://egress-proxy.egress.svc:4750 NO_PROXY=.svc,.cluster.local
```

**2. Read the names** that it uses at http://localhost:3000/d/egress. The user is `admin`:

```sh
kubectl -n egress port-forward svc/egress-grafana 3000:3000
kubectl -n egress get secret egress-grafana -o jsonpath='{.data.admin-password}' | base64 -d
```

Until its namespace is on the list of step 3, an app appears under its IP address.

**3. Close the namespace**, with the names that it may reach. From here on, an app that does not use the proxy has no way out:

```yaml
smokescreen:
  allowedDomains: [api.stripe.com, "*.github.com"]
  onlyWayOut:
    namespaces: [shop]
```

## Good to know

- **An app must use the proxy settings.** Most HTTP libraries read `HTTPS_PROXY`; some need an option. An app that ignores them
  loses its connection when you close the namespace.
- **The list of names is one for all closed namespaces**, not one per app.
- Pods that use the Kubernetes API, or a DNS cache on the node, need those addresses in `smokescreen.onlyWayOut.extraEgress`.
- **Vector runs as root and reads the node's log folder** (`hostPath`), which the `baseline` and `restricted` Pod Security levels
  refuse. Give the stack a namespace of its own. Vector collects only the proxy's log.
- An app appears by IP address, not by name, for the first seconds of a new pod, when a pod lived very briefly, or when its
  namespace is not closed.
- Names can stop resolving after about an hour on clusters that switched off extended service account tokens
  (`--service-account-extend-token-expiration=false`).
- After a change to `alertAfterRefusals`, restart Grafana. To be notified, add a contact point in Grafana.
- Loki accepts connections only from this namespace: whoever reaches it can read the log and write to it.
- Install the stack once per namespace: the proxy and Loki have fixed names.

## Values

| Value | Default | Meaning |
|---|---|---|
| `smokescreen.allowedDomains` | `[]` | names that apps may reach. Empty: every public name |
| `smokescreen.onlyWayOut.namespaces` | `[]` | existing namespaces to close |
| `smokescreen.replicaCount` | `2` | proxies |
| `alertAfterRefusals` | `20` | alert for an app with more refused requests in 10 minutes. `0`: none |
| `vector.tolerations`, `vector.resources` | | for the log reader on each node |
| `loki.persistence.size` | `8Gi` | the volume for the log |
| `smokescreen.*`, `loki.*`, `grafana.*` | | every value of that component's own chart |

## Release gate

On a kind cluster: an app reaches a public site before the install, and after it only through the proxy. Two apps then send a
known number of requests, allowed and refused. The test takes the queries out of the dashboard and asks Grafana, and the
numbers for each app, name and port have to match exactly. The app with many refused requests has to raise the alert, and the
other one must not. New pods of Vector and Loki must not lose a request or count one twice, and a pod in another namespace must
not reach Loki. The test does not look at the dashboard in a browser.
