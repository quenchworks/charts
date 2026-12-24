# Quenchworks database-health-stack

A database rarely fails without a warning. Its connections run out, a replica falls behind, a transaction stays open for
hours. This stack watches the PostgreSQL, MySQL, MariaDB, Redis and Valkey servers you list, sends an alert while there
is still time, and shows them side by side on one dashboard. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [postgres_exporter](https://github.com/prometheus-community/postgres_exporter), [mysqld_exporter](https://github.com/prometheus/mysqld_exporter), [redis_exporter](https://github.com/oliver006/redis_exporter) | ask each database how it is, one small Pod for each |
| [Prometheus](https://github.com/prometheus/prometheus) | finds the ones in trouble |
| [Alertmanager](https://github.com/prometheus/alertmanager) | tells you |
| [Grafana](https://github.com/grafana/grafana) | shows the dashboard |

## 1. Create a read-only user in each database

It can read statistics, and not change anything.

PostgreSQL:

```sql
CREATE USER monitor WITH PASSWORD 'choose-one';
GRANT pg_monitor TO monitor;
```

MySQL and MariaDB. `SELECT` on `performance_schema` is all it reads; it cannot see your tables:

```sql
CREATE USER 'monitor'@'%' IDENTIFIED BY 'choose-one' WITH MAX_USER_CONNECTIONS 3;
GRANT PROCESS, REPLICATION CLIENT ON *.* TO 'monitor'@'%';
GRANT SELECT ON performance_schema.* TO 'monitor'@'%';
```

On MariaDB also `GRANT SLAVE MONITOR ON *.* TO 'monitor'@'%';`

Redis and Valkey:

```sh
redis-cli ACL SETUSER monitor on '>choose-one' '~*' -@all +ping +info '+config|get' +client +latency +slowlog +dbsize
```

Put the password in a Secret, in the namespace of this stack:

```sh
kubectl create namespace database-watch
kubectl -n database-watch create secret generic shop-monitor --from-literal=password=choose-one
```

## 2. Install

`values.yaml`:

```yaml
databases:
  - name: shop
    type: postgresql            # postgresql, mysql (also MariaDB) or redis (also Valkey)
    address: shop-postgresql.shop:5432
    username: monitor
    existingSecret: shop-monitor
  - name: orders
    type: mysql
    address: orders-mysql.orders:3306
    username: monitor
    existingSecret: orders-monitor
```

```sh
helm install databases oci://ghcr.io/quenchworks/charts/database-health-stack -n database-watch -f values.yaml
```

List every replica as its own database, with the address of that one Pod or Service.

**The database must let the exporter in.** Our database charts accept connections from their own namespace only. Set
`networkPolicy.allowExternal: true` there, or install this stack next to the database.

**Nobody is told until you add a receiver.** For example, a Slack channel:

```yaml
alertmanager:
  alertmanagerConfig: |
    route:
      receiver: team
      group_by: [database]
      repeat_interval: 24h
    receivers:
      - name: team
        slack_configs:
          - api_url: https://hooks.slack.com/services/...
            channel: "#databases"
            send_resolved: true
```

E-mail, webhooks and the others are in the
[Alertmanager documentation](https://prometheus.io/docs/alerting/latest/configuration/#receiver). Install the stack once
per namespace: some of its names are fixed.

## The alerts

| Alert | Databases | When |
|---|---|---|
| `DatabaseDown` | all | no answer, or the login fails, for `alerts.downAfterMinutes` (2) |
| `ConnectionsAlmostFull` | all | `alerts.connectionsPercent` (85) of the allowed connections are in use for 5 minutes |
| `ReplicaBehind` | PostgreSQL, MySQL, MariaDB | a replica is more than `alerts.replicaLagSeconds` (60) behind for 5 minutes |
| `ReplicationStopped` | all | a replica gets no changes any more |
| `LongTransaction` | PostgreSQL | a transaction is open for `alerts.transactionMinutes` (60) |
| `Deadlocks` | PostgreSQL | transactions blocked each other, and one was ended |
| `TransactionIdsRunningOut` | PostgreSQL | half of the transaction IDs are used up. At the end it refuses every write |
| `MemoryAlmostFull` | Redis, Valkey | 90% of `maxmemory` is used and nothing may be evicted |
| `SaveFailed` | Redis, Valkey | the last snapshot failed, often because of a full disk |
| `DatabaseNotWatched` | all | its exporter does not answer, so no other alert can fire for it |

When **every** connection is taken, the exporter cannot log in either. Then you get `DatabaseDown`, not
`ConnectionsAlmostFull`.

Add your own rules under `ruleGroups`. Prometheus picks up a changed rule, limit or database by itself, without a restart.

## What it cannot see

- **Slow queries.** It tells you that a transaction is open for too long, not which query needs an index.
- **Backups.** [backup-stack](https://quench-works.com/charts/backup-stack/) is for those.
- **A full disk.** [volume-stack](https://quench-works.com/charts/volume-stack/) warns before a volume is full.
- **A PostgreSQL standby that only reads archived WAL files.** It never streams, so `ReplicationStopped` stays on. Leave
  it out of the list.
- **If the whole cluster or this stack is down, no alert goes out.** Watch the stack from outside as well.

## Good to know

- A changed password takes effect when the exporter restarts: `kubectl rollout restart deployment/database-shop`.
- With current MySQL versions a replica stops trying after 10 failed connections (`SOURCE_RETRY_COUNT`), and then stays stopped when the primary
  is back. `START REPLICA;` ends the alert.
- PostgreSQL over TLS: `sslmode: require`. Redis over TLS: `address: rediss://cache.shop:6379`.
- Only Pods in the namespace of the stack can read the exporters' metrics.
