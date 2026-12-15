# Quenchworks autoscaling-stack

Kubernetes autoscaling in one install: [metrics-server](https://github.com/kubernetes-sigs/metrics-server)
for the resource metrics API, [KEDA](https://keda.sh/) for event-driven and resource scaling, the
[Vertical Pod Autoscaler](https://github.com/kubernetes/autoscaler/tree/master/vertical-pod-autoscaler)
for right-sizing requests, and the [descheduler](https://github.com/kubernetes-sigs/descheduler)
for rebalancing pods. All images are QuenchWorks builds: CVE-gated, pinned by digest and
cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| metrics-server 0.9.1 | metrics-server 1.0.2026121400 | `<release>-metrics-server`, APIService `v1beta1.metrics.k8s.io` |
| KEDA 2.21.1 | keda 1.0.2026121400 | `<release>-keda-operator`, `<release>-keda-metrics-apiserver`, APIService `v1beta1.external.metrics.k8s.io` |
| Vertical Pod Autoscaler 1.8.1 | vertical-pod-autoscaler 1.0.2026121400 | `<release>-vertical-pod-autoscaler-{recommender,updater,admission-controller}` |
| descheduler 0.37.0 | descheduler 1.1.2026121500 | `<release>-descheduler`, every 5 minutes |
| unthrottle 1.10 (off by default) | unthrottle 1.10.2026121500 | `<release>-unthrottle-{operator,agent}`; `unthrottle.enabled=true` |
| unoom 1.1 (off by default) | unoom 1.1.2026121500 | `<release>-unoom-{operator,agent}`; `unoom.enabled=true` |
| Goldilocks 4.16.6 (off by default) | goldilocks 1.0.2026121500 | `<release>-goldilocks-{controller,dashboard}`; `goldilocks.enabled=true` |

The pieces meet through the Kubernetes metrics APIs rather than settings: KEDA's `cpu` and
`memory` scalers and the VPA recommender read `metrics.k8s.io`, which metrics-server serves.

## Install

One release per cluster (the APIServices and CRDs are cluster-scoped, and a cluster that already
runs metrics-server or KEDA must drop them first):

```sh
helm install as oci://ghcr.io/quenchworks/charts/autoscaling-stack -n autoscaling --create-namespace --wait
kubectl top nodes
```

metrics-server verifies kubelet certificates. Clusters whose kubelets serve certificates the
cluster CA did not sign (kind, some kubeadm setups) need `metrics-server.kubelet.insecureTLS=true`;
read the metrics-server chart before setting it.

## Per workload

Scale a Deployment on CPU with KEDA (it creates and owns the HPA `keda-hpa-<name>`):

```yaml
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata: { name: web }
spec:
  scaleTargetRef: { name: web }
  minReplicaCount: 1
  maxReplicaCount: 10
  triggers:
    - type: cpu
      metricType: Utilization
      metadata: { value: "70" }
```

KEDA's other scalers (queues, Prometheus queries, cron and many more) go in `triggers` the same way.

Get request recommendations with the VPA. `updateMode: "Off"` only recommends; `Initial` applies
them to new pods. Do not let the VPA act on CPU or memory for a workload KEDA scales on the same
resource.

```yaml
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata: { name: web }
spec:
  targetRef: { apiVersion: apps/v1, kind: Deployment, name: web }
  updatePolicy: { updateMode: "Off" }
```

## Values

Each component is configured under its chart's key: `metrics-server`, `keda`,
`vertical-pod-autoscaler` and `descheduler`. See those charts' READMEs for every value, including
the descheduler policy.

## Not included

Cluster (node) autoscaling: install the `cluster-autoscaler` chart for your cloud alongside.

## Release gate

The gate installs this stack into kind as one release and passes only when every image is a
QuenchWorks build, `kubectl top` answers, a KEDA cpu ScaledObject scales a busy Deployment above
one replica, the VPA recommender writes a recommendation for the same Deployment, and the
descheduler runs its loop without RBAC errors.

The chart depends on the `quench-common`, `metrics-server`, `keda`, `vertical-pod-autoscaler` and
`descheduler` charts from `oci://ghcr.io/quenchworks/charts`.
