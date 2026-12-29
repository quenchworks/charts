# Quenchworks Dkron

Hardened [Dkron](https://dkron.io): distributed cron. The servers choose a leader that starts each job on time and keeps the
history. When a node dies, another server becomes the leader and the schedule goes on. The image is built from source and runs as
uid 1001 on a read-only root. It is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install dkron oci://ghcr.io/quenchworks/charts/dkron -n dkron --create-namespace
kubectl port-forward -n dkron svc/dkron-dkron 8080:8080
```

Open `http://localhost:8080/ui/`.

## Dkron has no sign-in

**Whoever reaches its API can run commands in its pods.** So this chart lets nobody in, not even pods of the same namespace. A
port-forward works for everybody who has that right in the cluster. To open the UI to people, put a proxy that asks for a sign-in in
front, and name that proxy:

```yaml
networkPolicy:
  from:
    - podSelector: { matchLabels: { app.kubernetes.io/name: oauth2-proxy } }
```

- Your cluster's network plugin must enforce NetworkPolicies. Without that, every pod in the cluster can run commands here.
- Dkron's API also answers requests that other websites send from your browser. Close the port-forward when you are done.
- The nodes encrypt their gossip with a generated key, and a node without it cannot join.

## Jobs

Make them in the UI or over the API:

```bash
curl -X POST http://localhost:8080/v1/jobs -H 'Content-Type: application/json' -d '{
  "name": "rates",
  "schedule": "0 0 7 * * *",
  "timezone": "Europe/Madrid",
  "tags": {"pool": "server:1"},
  "executor": "shell",
  "executor_config": {"shell": "true", "command": "curl -fsS https://example.com/rates.json | jq .date"}
}'
```

**A job without tags runs on every node at the same time.** `"pool": "server:1"` means one run on one server. The schedule has six
fields and starts with the seconds.

Shell jobs run in these pods, with `bash`, `curl` and `jq`. For other tools, build an image on top of this one. Only `/var/lib/dkron`
and `/tmp` are writable. There are also executors for HTTP, gRPC, Kafka, NATS, RabbitMQ and Google Pub/Sub.

To keep the jobs away from the servers, run agents and use the tag `"pool": "agent:1"`:

```yaml
agent:
  replicaCount: 2
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `replicaCount` | `3` | Servers: 1, 3, 5 or 7. With three, one can be lost |
| `agent.replicaCount` | `0` | Agents that only run jobs |
| `networkPolicy.from` | `[]` | Who may reach the UI and the API |
| `timezone` | `Etc/UTC` | For jobs that name no time zone |
| `metrics.enabled` | `false` | Prometheus metrics at `/metrics` |
| `gossip.existingSecret` | `""` | Your own Secret with the key `encrypt` |
| `settings` | `{}` | More environment variables (`DKRON_*`), such as the mail server for notifications |
| `extraEnvVarsSecret` | `""` | A Secret with variables; jobs can read them |
| `resources`, `agent.resources` | up to 1 CPU, 512Mi | For Dkron and its jobs together |
| `persistence.size` | `2Gi` | `/var/lib/dkron` of each server: jobs and history |
| `terminationGracePeriodSeconds` | `60` | How long a stopping pod waits for its running jobs |

Usage statistics to Dkron's makers are off. An access list, TLS between the nodes and other features are part of Dkron Pro, which this
image is not.

## Two fixes that upstream does not have yet

Pods get new addresses when they restart, and Dkron 4.2.1 can lose a server over that while its health check still says that all is well:

- **All servers restart** and one gets the address that the leader had before. The leader then removes itself from its own cluster.
- **A server crashes and is back within seconds.** The others still know its name at the old address, and vote the new one out for good.

Our image has a small patch for each ([source](https://github.com/quenchworks/images/tree/main/apps/dkron)), and its boot test covers both.
The release test of this chart crashes the leader and restarts all servers at once, twice.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/dkron \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
