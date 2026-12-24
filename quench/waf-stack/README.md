# Quenchworks waf-stack

A web application firewall in front of an HTTP service that already runs in your cluster. Each part runs on a CVE-gated
image:

| Component | What it does |
|---|---|
| [HAProxy](https://github.com/haproxy/haproxy) | takes the requests, asks Coraza about each one, and passes on or refuses it |
| [Coraza SPOA](https://github.com/corazawaf/coraza-spoa) | checks each request with the OWASP Core Rule Set: SQL injection, cross-site scripting, scanners and more |

## Install

Start in `detect` mode. Everything passes, and the log shows what `block` would have refused:

```sh
helm install waf oci://ghcr.io/quenchworks/charts/waf-stack -n waf --create-namespace \
  --set global.waf.app=my-app.my-namespace:80 --set global.waf.mode=detect
```

Then point your Ingress, Gateway or load balancer at the service `waf-haproxy`, port 8080, instead of your app.

Use the app normally for a few days and look for refusals that you did not expect:

```sh
kubectl -n waf logs -l app.kubernetes.io/name=haproxy --tail=-1 | grep waf=deny
```

`rules=` lists the numbers of the rules that matched. When the list is clean, block:

```sh
helm upgrade waf oci://ghcr.io/quenchworks/charts/waf-stack -n waf --reset-then-reuse-values --set global.waf.mode=block
```

## Before you rely on it

- **Close the way around it.** Anything that can reach your app directly skips the firewall. Allow only the pods of
  `waf-haproxy` in your app's NetworkPolicy.
- **Large requests get 413 in block mode.** Coraza can check 48000 bytes of headers and body together. Without a limit, an
  attack behind enough padding gets through unseen, so larger requests are refused. That includes file uploads. With
  `global.waf.largeRequests: allow` they pass, and only the first part is checked.
- **Only requests are checked**, not the answers of your app. Messages inside a WebSocket are not checked either.
- **A rule set does not replace updates.** It stops known patterns of attack. It cannot know the faults of your app.

## Switch off a rule

Take the number from `rules=` in the log. `coraza-spoa.config` replaces the whole configuration, so keep the other lines:

```yaml
coraza-spoa:
  config: |
    bind: 0.0.0.0:9000
    log_level: info
    log_file: /dev/stdout
    log_format: json
    default_application: default
    applications:
      - name: default
        directives: |
          Include @coraza.conf-recommended
          Include @crs-setup.conf.example
          Include @owasp_crs/*.conf
          SecRuleEngine On
          SecRuleRemoveById 942100
        response_check: false
        transaction_ttl_ms: 60000
        log_level: info
        log_file: /dev/stdout
        log_format: json
```

Leave `SecRuleEngine On` in both modes: HAProxy decides whether to block.

## Good to know

- HAProxy looks up your app's address when it starts. If the service does not exist yet, HAProxy restarts until it does.
  If you delete and create the service again, run `kubectl -n waf rollout restart deployment/waf-haproxy`.
- Your app gets the address of the caller in `X-Forwarded-For`. Behind an ingress controller, HAProxy adds the address of
  the controller at the end of the list.
- HAProxy speaks plain HTTP to your app. End TLS at your ingress, or here with `haproxy.tls`.
- Install the stack once per namespace: its ConfigMap has a fixed name. One stack protects one service.

## Values

| Value | Default | Meaning |
|---|---|---|
| `global.waf.app` | required | the service to protect, as `name.namespace:port` |
| `global.waf.mode` | `block` | `block` refuses attacks with 403, `detect` only logs them |
| `global.waf.onError` | `deny` | in block mode, when Coraza does not answer: `deny` with 500, or `allow` |
| `global.waf.largeRequests` | `deny` | in block mode, more than 48000 bytes: `deny` with 413, or `allow` |
| `haproxy.replicaCount`, `coraza-spoa.replicaCount` | `2` | pods of each part |
| `haproxy.*`, `coraza-spoa.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, in front of go-httpbin, clean requests have to pass. Attacks in the query, a form, JSON and a header
have to get 403, also at the end of a 40 KB form and in a chunked one. Requests of 200 KB have to get 413. Detect mode has
to let all of them pass and log the rule. Without Coraza, requests have to get 500, or pass with `onError: allow`. The
test then replaces all pods and checks the blocking again. It does not measure speed or false alarms on real traffic.
