# Quenchworks cilium-stack

[Cilium](https://cilium.io/) with flow visibility in one install: the eBPF agent and operator
(CNI, NetworkPolicy, L7 policy through cilium-envoy) with Hubble on over mutual TLS, Hubble Relay
collecting every node's flows, and Hubble UI to browse them. All images are QuenchWorks builds:
CVE-gated, pinned by digest and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| Cilium 1.20.5 agent, operator, cilium-envoy | cilium 1.2.2026121300 | DaemonSets `<release>-cilium`, `<release>-cilium-envoy`, Deployment `<release>-cilium-operator` |
| Hubble Relay 1.20.5 | hubble-relay 1.0.2026121000 | Deployment and Service `hubble-relay` |
| Hubble UI 0.13.7 | hubble-ui 1.0.2026121000 | Deployment and Service `hubble-ui` |

## Install

On a cluster started without a CNI (kind: `networking.disableDefaultCNI: true`), once per cluster:

```bash
helm install stack oci://ghcr.io/quenchworks/charts/cilium-stack -n kube-system
RELAY=$(kubectl -n kube-system get svc hubble-relay -o jsonpath='{.spec.clusterIP}')
kubectl -n kube-system exec ds/stack-cilium -c cilium-agent -- hubble observe --server $RELAY:80 --last 20
kubectl -n kube-system port-forward svc/hubble-ui 8080:80
```

The stack wires Hubble once: the cilium chart generates a CA, the Hubble server certificates and
the relay's client certificate (`hubble-relay-client-certs`); the relay dials
`hubble-peer.kube-system:443` with it, and the UI reads the relay at
`hubble-relay.kube-system:80`. It must go into `kube-system`; the install refuses any other
namespace.

The agent pods run on the host network, where cluster DNS names do not resolve, so the hubble CLI
inside them dials the relay by its ClusterIP.

Values for each component go under `cilium`, `hubble-relay` and `hubble-ui`.

## Not included

TLS on the relay's own API (the UI and the hubble CLI reach it in plaintext inside the cluster),
Hubble metrics, and an Ingress for the UI.

## Release gate

The gate installs this stack into a two-node kind cluster with no default CNI and passes only when
every image is a QuenchWorks build, Hubble Relay reports every node connected and serves flows
from each node, and Hubble UI serves its page with its backend connected to the relay. The
datapath itself (overlay, DNS, NetworkPolicy, L7 policy, per-agent Hubble) is the cilium chart's
gate.

The chart depends on the `quench-common`, `cilium`, `hubble-relay` and `hubble-ui` charts from
`oci://ghcr.io/quenchworks/charts`.
