# Quenchworks goldilocks

[Goldilocks](https://goldilocks.docs.fairwinds.com) 4.16: the controller creates a VerticalPodAutoscaler in
recommendation-only mode (`updateMode: Off`) for each workload in a labelled namespace, and the dashboard
shows the CPU and memory requests each one recommends, per container. Nothing is resized: you read the
numbers and set requests yourself. The image builds Goldilocks from source; CVE-gated, cosign-signed and
pinned by digest.

```sh
helm install vpa oci://ghcr.io/quenchworks/charts/vertical-pod-autoscaler -n vpa --create-namespace \
  --set updater.enabled=false --set admissionController.enabled=false
helm install goldilocks oci://ghcr.io/quenchworks/charts/goldilocks -n goldilocks --create-namespace
kubectl label namespace my-app goldilocks.fairwinds.com/enabled=true
kubectl -n goldilocks port-forward svc/goldilocks-goldilocks-dashboard 8080:80   # http://127.0.0.1:8080/dashboard
```

It needs the VPA recommender and CRDs (above) and metrics-server.

What differs from upstream's chart:

- Nonroot (uid 1001) on a read-only root filesystem, no capabilities.
- The ClusterRoles grant the workload kinds Goldilocks resolves (Deployments, StatefulSets, DaemonSets,
  ReplicaSets, Jobs, CronJobs, Argo Rollouts) instead of every resource in the `apps` group.
- No Ingress: the dashboard has no login. Reach it through port-forward, or put an authenticating proxy in
  front of the `<release>-goldilocks-dashboard` Service.
- No VPA bundled: install the catalog's vertical-pod-autoscaler chart (only the recommender is needed).

## Values

| Key | Default | Notes |
|---|---|---|
| `controller.onByDefault` | `false` | `true`: every namespace not labelled `goldilocks.fairwinds.com/enabled=false` |
| `dashboard.excludeContainers` | `linkerd-proxy,istio-proxy` | Sidecars left out of the dashboard |
| `dashboard.replicas` | `1` | The dashboard is stateless |
| `service.type` / `service.port` | `ClusterIP` / `80` | The dashboard Service |
| `controller.enabled` / `dashboard.enabled` | `true` | Run either component alone |

## Release gate

Every release installs metrics-server, the VPA recommender and the chart on kind, labels a namespace, and
checks that the controller creates a recommendation-only VPA for a Deployment, that the recommender fills it
in, that the dashboard lists the workload, and that neither component logs an RBAC error.
