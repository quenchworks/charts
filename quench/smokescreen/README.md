# Quenchworks Smokescreen

Hardened [Smokescreen](https://github.com/stripe/smokescreen), Stripe's egress proxy. Workloads
send outbound HTTP and HTTPS through it; it refuses private, loopback and link-local
destinations (so a server-side request forgery cannot reach internal services or the cloud
metadata endpoint), and an optional egress ACL limits which domains each role may reach. The
image is built from source, runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned
by digest.

## Install

```bash
helm install egress oci://ghcr.io/quenchworks/charts/smokescreen
# in the workload
HTTPS_PROXY=http://egress-smokescreen:4750 HTTP_PROXY=http://egress-smokescreen:4750
```

Inside a cluster every pod and Service IP is private, so Smokescreen reaches the internet and
refuses in-cluster targets until you open them.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `port` | `4750` | HTTP and CONNECT proxy port |
| `allowRanges`, `allowAddresses` | `[]` | Private CIDRs or `IP[:PORT]` to allow |
| `denyRanges`, `denyAddresses` | `[]` | More destinations to refuse |
| `allowedDomains` | `[]` | The outside names that clients may reach, everything else is refused. Empty: every public name |
| `onlyWayOut.namespaces` | `[]` | Namespaces whose pods can leave the cluster only through this proxy |
| `onlyWayOut.extraEgress` | `[]` | More that those pods may reach directly, as NetworkPolicy egress rules |
| `egressAcl` | `{}` | Instead of `allowedDomains`: an [egress ACL](https://github.com/stripe/smokescreen#egress-acls) with a rule per role. A role comes from the client's TLS certificate. Without TLS, every client gets the `default` rule |
| `denyMessage` | `""` | Text appended to the deny response |
| `metrics.enabled` | `true` | Prometheus metrics on 9810 |
| `extraArgs` | `[]` | More flags (`--timeout`, `--tls-server-bundle-file` with `extraVolumes`) |

## Only the names that you list

```bash
helm install egress oci://ghcr.io/quenchworks/charts/smokescreen -n egress --create-namespace \
  --set 'allowedDomains={api.stripe.com,*.github.com}' --set 'onlyWayOut.namespaces={shop}'
```

Pods in `shop` can still talk to everything in the cluster. Outside it, they reach `api.stripe.com` and the names below
`github.com`, and only through the proxy, so give them `HTTPS_PROXY` and `HTTP_PROXY` as above, plus
`NO_PROXY=.svc,.cluster.local` for calls inside the cluster.

- It needs a network plugin that enforces NetworkPolicy. Test it: a direct `curl` to the outside must fail.
- Pods that use the Kubernetes API, or a DNS cache on the node, need those addresses in `onlyWayOut.extraEgress`.
- Any pod in the cluster that has internet access is a way around this. List every namespace that you want closed.
- Names are still looked up through the cluster's DNS, which can carry data out.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/smokescreen \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Upgrading to chart 1.2

`egressAcl` without client certificates used to refuse every request with status 407. Those clients now get the ACL's
`default` rule. With a `--tls-` flag in `extraArgs`, nothing changes.

## Upgrading to Smokescreen 1.0

- HTTP header, request-read and response-write timeouts are now 300 seconds each. Check
  them if you proxy long uploads or streaming responses.
- Startup stops if a configured CRL file does not load.
- Prometheus now listens on `127.0.0.1` by default. The chart has always set
  `--prometheus-listen-ip=0.0.0.0`, so scraping keeps working.
