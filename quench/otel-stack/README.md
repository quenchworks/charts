# Quenchworks otel-stack

OpenTelemetry in one install: the [OpenTelemetry Operator](https://github.com/open-telemetry/opentelemetry-operator)
for auto-instrumentation, one [Collector](https://opentelemetry.io/docs/collector/) that receives
OTLP from the whole cluster, and [Jaeger](https://www.jaegertracing.io/) storing the traces the
collector forwards and serving trace search. All images are QuenchWorks builds: CVE-gated, pinned
by digest and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| OpenTelemetry Operator 0.159.0 | opentelemetry-operator 1.0.2026121300 | Deployment `<release>-opentelemetry-operator`, CRDs `opentelemetry.io` |
| OpenTelemetry Collector 0.165.0 | otel-collector 1.0.2026121300 | Deployment and Service `otel-collector` |
| Jaeger 2.21.0 | jaeger 1.0.2026121000 | Deployment and Service `jaeger` |

The stack wires the pieces together: the collector's traces pipeline exports OTLP to
`jaeger:4317`, and the collector's NetworkPolicy admits every namespace (the component chart
admits only its own), because instrumented applications run elsewhere. Metrics and logs go to the
collector's debug exporter until you add backends under `otel-collector.config`.

## Install

One release per cluster (the operator's CRDs and webhooks are cluster-scoped):

```sh
helm install otel oci://ghcr.io/quenchworks/charts/otel-stack -n otel --create-namespace --wait
```

Send OTLP to `otel-collector.otel:4317` (gRPC) or `otel-collector.otel:4318` (HTTP). Search traces:

```sh
kubectl -n otel port-forward svc/jaeger 16686
```

Jaeger keeps traces in memory by default, so they are lost when its pod restarts. Set
`jaeger.config.yaml` to a Jaeger v2 config with a storage backend for anything you keep (see the
jaeger chart).

## Instrument a workload

The chart creates no Instrumentation: Helm cannot create a resource whose CRD it installs in the
same release. Create one in each application namespace after install:

```yaml
apiVersion: opentelemetry.io/v1alpha1
kind: Instrumentation
metadata: { name: default, namespace: my-app }
spec:
  exporter: { endpoint: http://otel-collector.otel:4318 }
```

Then annotate pods. `instrumentation.opentelemetry.io/inject-sdk: "true"` sets the OTEL_*
environment for an app that already carries an SDK. The language annotations (`inject-java`,
`inject-python`, `inject-nodejs`, `inject-dotnet`, `inject-go`) add an agent through an init
container. QuenchWorks does not build those agent images: they come from upstream unless you set
`opentelemetry-operator.images` (see the opentelemetry-operator chart).

## Values

Each component is configured under its chart's key: `opentelemetry-operator`, `otel-collector`
and `jaeger`. See those charts' READMEs for every value. Keep `otel-collector.fullnameOverride`
and `jaeger.fullnameOverride`: the collector's exporter and the README's endpoints use those
names. To keep the collector namespace-local, set `otel-collector.networkPolicy.allowExternal: false`.

## Not included

An Instrumentation or OpenTelemetryCollector (see above), auto-instrumentation agent images, and
persistent trace storage.

## Release gate

The gate installs this stack into kind as one release and passes only when every image is a
QuenchWorks build, a span sent to the collector over OTLP/HTTP is searchable in Jaeger under its
service name, and the operator injects an Instrumentation into an annotated pod in another
namespace with the stack's collector as its endpoint.

The chart depends on the `quench-common`, `opentelemetry-operator`, `otel-collector` and `jaeger`
charts from `oci://ghcr.io/quenchworks/charts`.
