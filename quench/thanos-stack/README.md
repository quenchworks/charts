# Quenchworks thanos-stack

Long-term metrics in one install: [Prometheus](https://prometheus.io/) scraping and remote-writing
to [Thanos](https://thanos.io/) Receive, Thanos Query serving one PromQL view over everything
received, and [Grafana](https://grafana.com/) with Thanos as its default datasource. All images are
QuenchWorks builds: CVE-gated, pinned by digest and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| Prometheus 3.15.1 | prometheus 1.0.2026121300 | `<release>-prometheus` |
| Thanos 0.42.5 | thanos 1.0.2026121300 | `thanos-receive` (remote-write on 19291, TSDB on a PVC), `thanos-query` (PromQL on 10902) |
| Grafana 13.1.9 | grafana 0.0.26 | `<release>-grafana`, datasource `Thanos` (uid `thanos`) |

The stack wires them: Prometheus carries the external label `prometheus: thanos-stack` and
remote-writes every sample to `http://thanos-receive:19291/api/v1/receive`, and Grafana's
provisioned datasource points at `http://thanos-query:10902`. Thanos' Service names are fixed
(`thanos.fullnameOverride: thanos`), so keep that value.

## Install

```sh
helm install ts oci://ghcr.io/quenchworks/charts/thanos-stack -n metrics --create-namespace --wait
kubectl -n metrics port-forward svc/ts-grafana 3000
```

Grafana's user is `admin`; the password is in Secret `ts-grafana` key `admin-password`.

## More Prometheus servers

Point each one's `remote_write` at `http://thanos-receive.metrics:19291/api/v1/receive` and give
it its own `external_labels` (for example `cluster: eu-1`). Thanos Query then answers across all of
them, and the labels tell the series apart.

## Long-term storage

Receive keeps 15 days on its volume (`thanos.receive.retention`, `thanos.receive.persistence.size`).
For more, set `thanos.objstoreConfig` to an S3, GCS or Azure bucket, turn on
`thanos.receive.objstore.enabled` to upload blocks, and enable `thanos.store` (query over the bucket)
and `thanos.compact` (downsampling and retention). See the thanos chart.

## Values

Each component is configured under its chart's key: `prometheus`, `thanos` and `grafana`. Setting
`prometheus.config.prometheusYaml` replaces the whole file, so keep the `remote_write` block and
`external_labels` in your version.

## Not included

Alerting (Alertmanager, Thanos Ruler), the Prometheus Operator, and object storage.

## Release gate

The gate installs this stack into kind as one release and passes only when every image is a
QuenchWorks build, Prometheus' own `up` series reaches Thanos Query carrying the stack's external
label and receive's tenant_id label (only the remote-write path adds both), and Grafana's Thanos
datasource returns the same series through Grafana's proxy.

The chart depends on the `quench-common`, `prometheus`, `thanos` and `grafana` charts from
`oci://ghcr.io/quenchworks/charts`.
