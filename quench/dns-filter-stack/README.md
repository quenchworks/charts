# Quenchworks dns-filter-stack

DNS for a network, without ads and malware and without an outside resolver that sees every lookup. Each part runs on a
CVE-gated image:

| Component | What it does |
|---|---|
| [Blocky](https://github.com/0xERR0R/blocky) | answers DNS, refuses the names on the block lists, keeps answers in memory |
| [Unbound](https://nlnetlabs.nl/projects/unbound/) | looks up everything else itself, from the root servers down, and checks DNSSEC signatures |

## Install

```sh
helm install dns oci://ghcr.io/quenchworks/charts/dns-filter-stack -n dns --create-namespace
```

Try it. The first name resolves, the second gets `0.0.0.0`:

```sh
for name in example.com ad.doubleclick.net; do
  kubectl -n dns run dnstest -i --rm --restart=Never --image=ghcr.io/quenchworks/images/busybox:1.38.0 \
    --command -- nslookup $name dns-blocky
done
```

To serve a home or office network, give the service an address there and hand it out as the DNS server in your router:

```sh
helm upgrade dns oci://ghcr.io/quenchworks/charts/dns-filter-stack -n dns --reset-then-reuse-values \
  --set blocky.service.type=LoadBalancer --set blocky.service.externalTrafficPolicy=Local
```

## Before you rely on it

- **Keep it off the internet.** Blocky answers everyone who can reach it. An open resolver gets abused to attack others.
- **Unbound needs port 53 to the internet**, UDP and TCP. Some networks block that or answer in place of the real servers.
  Lookups then fail with `SERVFAIL`.
- **A lookup is private from resolvers, not from your provider.** Unbound asks without encryption, so your internet
  provider can still read it.
- **When the lists cannot be downloaded, nothing is blocked.** Blocky starts anyway and says so in its log. It loads the
  lists again every 24 hours and after a restart.
- **With all Unbound pods down**, names that are not in memory fail. Nothing falls back to a public resolver.

## Your own names, and exceptions

`customDNS` answers a name itself. `allowlists` takes a name off the block list of the same group:

```yaml
blocky:
  config:
    customDNS:
      mapping:
        nas.home.arpa: 192.168.1.20
    blocking:
      allowlists:
        ads:
          - |
            ad.doubleclick.net
```

`blocky.config` is Blocky's own configuration, so [every setting there](https://0xerr0r.github.io/blocky/latest/configuration/)
works, such as other lists or groups of clients.

## Good to know

- Blocky answers names under `.lan`, `.home`, `.corp`, `.internal` and `.private` with "does not exist" and never asks
  Unbound. `customDNS` still works for them. To answer them in Unbound, set
  `blocky.config.specialUseDomains.rfc6762-appendixG` to `false`.
- The block list is [StevenBlack/hosts](https://github.com/StevenBlack/hosts), about 92,000 names in December 2026. It
  blocks exact names, not everything below them.
- Lookups are not logged, and errors do not name what was asked. For a log of who asked what, set
  `blocky.config.queryLog.type` to `console` and `blocky.config.log.privacy` to `false`.
- Each Blocky pod has its own memory of answers. Switching blocking off through its API reaches one pod only.
- A value in `unbound.config` replaces the default text. Keep the `access-control` line if your pods have addresses in
  100.64.0.0/10.
- Install the stack once per namespace: the service of Unbound has a fixed name.
- Metrics are at port 4000 of Blocky, `/metrics`.

## Values

| Value | Default | Meaning |
|---|---|---|
| `blocky.config.blocking.denylists.ads` | StevenBlack/hosts | the lists of names to refuse |
| `blocky.config.queryLog.type` | `none` | `console` logs every lookup with the address of the client |
| `blocky.service.type` | `ClusterIP` | `LoadBalancer` to serve a network outside the cluster |
| `blocky.replicaCount`, `unbound.replicas` | `2` | pods of each part |
| `blocky.*`, `unbound.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, names have to resolve and names on the real block list have to get `0.0.0.0`, over UDP and TCP. A broken
DNSSEC signature has to be refused. A name that only Unbound knows has to come through Blocky. No lookup may show up in the
log, not even a failed one. Without Unbound, a new name has to fail while blocking goes on. The example above has to work as written, and all of
it again after new pods. The test does not measure speed.
