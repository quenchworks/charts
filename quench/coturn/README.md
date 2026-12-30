# QuenchWorks coturn

[coturn](https://github.com/coturn/coturn) is a TURN and STUN server. It relays voice
and video when two callers cannot reach each other directly. Matrix, Jitsi, Nextcloud
Talk and LiveKit can use it. The image is built from source, runs nonroot on a
read-only root filesystem, and is signed and pinned by digest.

## Install

```sh
helm install turn oci://ghcr.io/quenchworks/charts/coturn \
  --set realm=turn.example.com \
  --set externalIP=203.0.113.10
```

Your application needs the server's address and the shared secret, which the chart
generates once:

```sh
kubectl get secret turn-coturn -o jsonpath='{.data.static-auth-secret}' | base64 -d
```

It signs short-lived logins with it (the TURN REST API). In Synapse, for example:

```yaml
turn_uris: ["turn:turn.example.com:3478?transport=udp", "turn:turn.example.com:3478?transport=tcp"]
turn_shared_secret: "<the secret>"
turn_user_lifetime: 86400000
turn_allow_guests: false
```

## Reaching it from outside

A relayed call needs port 3478 and the relay ports to be reachable, at the address
you set as `externalIP`. There are two ways.

**The node's own network.** This is what coturn's own notes on containers recommend.
No port is listed one by one, so the range can be the full one. Pick the node with a
public address and open the ports in its firewall:

```yaml
hostNetwork: true
externalIP: 203.0.113.10 # the node's public address
relay: { minPort: 49152, maxPort: 65535 }
nodeSelector: { kubernetes.io/hostname: edge-1 }
```

**A LoadBalancer.** Every relay port is listed on the Service, so the range has to be
small (200 ports at most, 20 by default). Your load balancer must take UDP and TCP on
one address:

```yaml
externalIP: 203.0.113.10 # the load balancer's address
service:
  type: LoadBalancer
  loadBalancerIP: 203.0.113.10
  externalTrafficPolicy: Local
```

## Private addresses are refused

A TURN server sends packets where its users ask it to. By itself coturn would also send
them to private addresses, so a caller could reach the network behind it. This chart
refuses private, loopback, link-local and other special addresses. To allow some, list
addresses or ranges (coturn does not read CIDR):

```yaml
allowedPeers:
  - 10.0.5.0-10.0.5.255
```

When you set `externalIP`, coturn allows the Pod's own address, so two callers can both
use this server.

## TLS

```yaml
tls:
  enabled: true
  certManager:
    enabled: true
    issuerRef: { name: letsencrypt }
    dnsNames: [turn.example.com]
```

`turns:turn.example.com:5349` then works over TLS and DTLS. Without cert-manager or
your own Secret the chart makes a certificate itself, which browsers do not trust.
Restart the Deployment after the certificate changes.

## More settings

`config` takes more lines for
[turnserver.conf](https://github.com/coturn/coturn/blob/4.19.2/examples/etc/turnserver.conf):

```yaml
config: |
  total-quota=200
  user-quota=12
  max-bps=1000000
```

## Values

| Key | Default | Notes |
| --- | --- | --- |
| `realm` | `turn.example.com` | The TURN realm, normally the server's name. |
| `externalIP` | `""` | The public address for relays. Empty works only inside the cluster. |
| `relay.minPort`, `relay.maxPort` | `49152`, `49171` | The UDP ports calls are relayed on. |
| `hostNetwork` | `false` | Listen on the node's own network. |
| `auth.sharedSecret` | (generated) | Kept in the Secret `<release>-coturn`. |
| `auth.existingSecret` | `""` | Your own Secret with a key `static-auth-secret`. |
| `allowedPeers`, `deniedPeers` | `[]` | Addresses or ranges to allow or to refuse. |
| `config`, `extraArgs` | `""`, `[]` | More lines for turnserver.conf, more flags. |
| `metrics.enabled` | `false` | Prometheus metrics on a ClusterIP Service of their own, `<release>-coturn-metrics`. |
| `service.type` | `ClusterIP` | `ClusterIP`, `NodePort` or `LoadBalancer`. |
| `service.port`, `service.tlsPort` | `3478`, `5349` | TURN, and TURN over TLS. |
| `service.externalTrafficPolicy` | `""` | `Local` keeps the caller's address. |
| `tls.*` | off | `existingSecret`, `certManager` or a generated certificate. |
| `replicaCount` | `1` | A call lives in one Pod. |
| `networkPolicy.enabled` | `true` | Opens the TURN and relay ports; metrics only to the namespace. |

The shared `quench-common` settings work too: scheduling, probes, sidecars, init
containers, extra environment and volumes, security contexts.

## Verify the image

```sh
cosign verify ghcr.io/quenchworks/images/coturn \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Uninstall

```sh
helm uninstall turn
```

The Secret with the shared secret stays, so a new install with the same name keeps
working with your application. `kubectl delete secret turn-coturn` removes it.
