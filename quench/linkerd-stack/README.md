# Quenchworks linkerd-stack

[Linkerd](https://linkerd.io) in one install: its CRDs, the CNI plugin that sets up each meshed
pod's traffic redirection, and the control plane. Annotated workloads get the linkerd-proxy
sidecar and talk mutual TLS with a certificate for their ServiceAccount. All images are QuenchWorks
builds: CVE-gated, pinned by digest and cosign-signed.

Tracks Linkerd's EDGE releases (edge-26.12.5 with linkerd2-proxy v2.381.0): upstream has not cut an
open stable release since stable-2.14.10.

| Component | Chart | Name in the cluster |
|---|---|---|
| Linkerd CRDs (policy, ServiceProfile, egress, rate limits, external workloads) | linkerd-crds 0.1.2026122200 | 9 CustomResourceDefinitions |
| Linkerd CNI plugin 1.7.2 and repair controller | linkerd-cni 1.2.2026122000 | DaemonSet `linkerd-cni` |
| Control plane edge-26.12.4 | linkerd 1.1.2026122200 | Deployments `linkerd-destination`, `linkerd-identity`, `linkerd-proxy-injector` |

Object names are upstream's fixed names, because the injected proxies dial and verify them by name:
install one release per cluster, in namespace `linkerd`.

## Install

Linkerd's identity is the mesh's certificate authority, and this chart does not invent one. Create
a trust anchor and an issuer signed by it, store the issuer as a Secret, then install:

```sh
kubectl create namespace linkerd

# a trust anchor and an issuer signed by it (keep ca.key offline)
openssl req -new -x509 -nodes -days 3650 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
  -keyout ca.key -out ca.crt -subj "/CN=root.linkerd.cluster.local" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -new -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
  -keyout issuer.key -out issuer.csr -subj "/CN=identity.linkerd.cluster.local"
printf 'basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n' > ext
openssl x509 -req -in issuer.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -extfile ext -out issuer.crt
kubectl -n linkerd create secret generic linkerd-identity-issuer \
  --from-file=crt.pem=issuer.crt --from-file=key.pem=issuer.key

helm install linkerd-stack oci://ghcr.io/quenchworks/charts/linkerd-stack -n linkerd \
  --set-file linkerd.identity.trustAnchorsPEM=ca.crt \
  --set linkerd.identity.existingSecret=linkerd-identity-issuer --wait
```

The issuer's CN must be `identity.<namespace>.<trustDomain>` (`identity.linkerd.cluster.local` for
the defaults): the identity controller refuses any other.

The CNI plugin and the control plane start together, so a pod can start before the plugin joins
its node's CNI chain. Restarting a container keeps the pod's sandbox, so such a pod would never get
its traffic redirect; the CNI repair controller (on in this stack) deletes any pod whose
`linkerd-network-validator` failed, and it starts again under the plugin. On a fresh cluster the
control-plane pods are replaced once.

## Mesh a workload

```sh
kubectl annotate namespace web linkerd.io/inject=enabled
kubectl -n web rollout restart deploy
kubectl get --raw /api/v1/namespaces/web/pods/<pod>:4191/proxy/metrics | grep 'tls="true"'
```

The injector adds the `linkerd-proxy` native sidecar and a `linkerd-network-validator` init
container, never a privileged `linkerd-init`.

## Values

Each component is configured under its chart's key: `linkerd-crds`, `linkerd-cni` and `linkerd`.
See those charts' READMEs for every value.

## Not included

linkerd-viz is a separate release (the linkerd-viz chart, in its own namespace): its tap and
metrics API create Linkerd policy resources, which Helm cannot map in the same release that
installs their CRDs, and it must run in a namespace the injector meshes. Also not included:
multicluster, the heartbeat CronJob, the ServiceProfile and policy validating webhooks, and a
NetworkPolicy.

## Release gate

The gate installs this stack into kind as one release with freshly generated certificates. It
requires every image to be a QuenchWorks build, every control-plane proxy to hold its identity
certificate, the policy server to answer, and an injected pod with no `linkerd-init` to reach
another injected pod with `tls="true"` on its proxy's outbound metrics, naming the server's mesh
identity.

The chart depends on the `quench-common`, `linkerd-crds`, `linkerd-cni` and `linkerd` charts from
`oci://ghcr.io/quenchworks/charts`.
