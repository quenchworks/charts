# Quenchworks load-test-stack

Load tests that leave a record, so you can compare one run with the last. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [k6](https://github.com/grafana/k6) | runs your test script, by hand or on a schedule |
| [Prometheus](https://github.com/prometheus/prometheus) | keeps the results for a year |
| [Grafana](https://github.com/grafana/grafana) | shows the runs next to each other |

## Install

**Installing it sends no load.** Write a test first, for example `test.js`:

```js
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  vus: 10,
  duration: '1m',
  thresholds: { http_req_duration: ['p(95)<500'], http_req_failed: ['rate<0.01'] },
};

export default function () {
  const res = http.get('http://my-app.default.svc');
  check(res, { 'status is 200': (r) => r.status === 200 });
}
```

```sh
helm install lt oci://ghcr.io/quenchworks/charts/load-test-stack -n load-tests --create-namespace \
  --set-file k6.script=test.js
```

## Run a test

```sh
kubectl -n load-tests create job before-the-change --from=cronjob/lt-k6
kubectl -n load-tests logs -f job/before-the-change
```

The name of the Job is the name of the run, so choose one that you will recognise. A run that misses a threshold is a failed
Job, and its results are kept as well.

Then compare the runs at http://localhost:3000/d/load-tests. The user is `admin`:

```sh
kubectl -n load-tests port-forward svc/lt-grafana 3000:3000
kubectl -n load-tests get secret lt-grafana -o jsonpath='{.data.admin-password}' | base64 -d
```

## Every night

```yaml
k6:
  cronjob:
    suspend: false
    schedule: "0 3 * * *"
```

## Good to know

- **Test only what is yours, and think about where the load ends up.** A test against production is load on production.
- **Give URLs with an id in them one name**, or every id becomes a series of its own and Prometheus fills up:
  `http.get(url, { tags: { name: 'product page' } })`.
- **k6 has limits too.** With 1 CPU and 1Gi it can be slower than the app that it tests. Raise `k6.resources` for more
  virtual users, and compare only runs with the same limits.
- **Two runs with the same name are added together.** Kubernetes refuses the name while the first Job exists, so delete a Job
  only when you will not use its name again.
- **Read the numbers from the table, the course of a run from the graphs.** k6 sends its results every 5 seconds, so a run of a
  few seconds, or a short burst of failures, is counted in the table and may be missing in the graphs.
- To change the test, run `helm upgrade` with another `--set-file k6.script=`.
- Pods in other namespaces cannot reach Prometheus, which needs a network plugin that enforces NetworkPolicy. Pods in this
  namespace can also write results.
- Install the stack once per namespace: Prometheus and a ConfigMap have fixed names.

## Values

| Value | Default | Meaning |
|---|---|---|
| `k6.script` | sends nothing | your test. Use `--set-file` |
| `k6.cronjob.suspend` | `true` | `false`: run on the schedule |
| `k6.cronjob.schedule` | `0 3 * * *` | when |
| `k6.resources` | 1 CPU, 1Gi | the limit for one run |
| `prometheus.config.retentionTime` | `365d` | how long results are kept |
| `prometheus.persistence.size` | `8Gi` | the volume for them |
| `k6.*`, `prometheus.*`, `grafana.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, against go-httpbin: installing the stack must not start a run. Two runs by hand and one on a schedule have
to be stored under their own names. The test takes the queries out of the dashboard and asks Grafana: the number of requests,
the failed ones and the 95th percentile have to fit what each run did. A run that misses its threshold has to be a failed Job
with stored results. The results have to survive new pods, and a pod in another namespace must not reach Prometheus. The test
does not look at the dashboard in a browser.
