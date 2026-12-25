# Quenchworks pihole

[Pi-hole](https://pi-hole.net) v6: DNS ad and tracker blocking for a whole network, with a web UI and REST API,
blocklists (gravity), groups and per-client rules, local DNS records and a query log. The image builds FTL
(Pi-hole's dnsmasq-based DNS server with its embedded web server and SQLite) from source on Wolfi, with the
core scripts and the web interface from their release tags. CVE-gated, cosign-signed and pinned by digest.

```sh
helm install pihole oci://ghcr.io/quenchworks/charts/pihole --set service.type=LoadBalancer
```

Then point clients, or your router's DHCP DNS option, at the LoadBalancer address. The admin password is
generated into the release Secret (`password` key) and kept across upgrades; set `auth.password` or
`auth.existingSecret` to choose it.

What differs from upstream's container:

- Nonroot (uid 1001) on a read-only root filesystem: DNS listens on 5353 and the web UI on 8080; the Service
  publishes 53 (UDP and TCP) and 80. No capabilities.
- No DHCP server: it needs NET_ADMIN and host networking. Keep DHCP on your router.
- No built-in HTTPS (FTL is built without mbedTLS): put the web UI behind `ingress` with TLS.
- Settings come from `FTLCONF_*` environment variables (add more with `extraEnvVars`, e.g.
  `FTLCONF_dns_hosts`), or from the web UI, which writes `pihole.toml` on the volume. A setting given as an
  environment variable is read-only in the web UI.
- `dns.listeningMode` is `ALL`: queries arrive through the Service from outside the pod's subnet. Keep the
  Service off the public internet (the NetworkPolicy admits every source by default; narrow it with
  `networkPolicy.allowExternal=false`) or Pi-hole becomes an open resolver.

## Values

| Key | Default | Notes |
|---|---|---|
| `service.type` | `ClusterIP` | `LoadBalancer` to serve a network |
| `service.dnsPort` / `service.port` | `53` / `80` | DNS (UDP and TCP) and the web UI |
| `dns.upstreams` | Quad9 | Where unblocked queries go |
| `auth.password` / `auth.existingSecret` | generated | The web UI and API password |
| `listUpdate.enabled` / `.schedule` | `true` / `37 3 * * 0` | Downloads the block lists again every Sunday. The Job fails when one could not be downloaded |
| `persistence.size` | `2Gi` | `/etc/pihole`: config, gravity and query databases |
| `ingress.*` | off | The web UI with TLS |

## Upgrading to 1.2

Block lists are now downloaded again once a week. Before, they were loaded at the first start and never
again. To load them right after the upgrade, run the job once:

```sh
kubectl create job --from=cronjob/<release>-pihole-lists lists-now
```

## Upgrading to 1.1 (Pi-hole 2026.12)

Upstream's release addresses 21 security advisories in FTL, Core, Web and its own image,
including an FTL crash that needs no login (GHSA-x9cg-8x46-m9cp). A timed disable of blocking
now lives in memory only: restarting the pod during the timer turns blocking back on.

## Release gate

Every release installs the chart on kind and, from a pod in the cluster, resolves `pi.hole` over UDP and TCP
through the Service, logs in to the API with the configured password, adds a deny rule and checks that the
name then resolves to 0.0.0.0, and that the rule survives a pod replacement. It also checks that the default
block list is taken in, and runs the weekly update once with that list and once with a dead one, which must fail.
