#!/usr/bin/env bash
# database-health-stack gate, on the current kind cluster, with real servers: PostgreSQL, MySQL and Redis, each with a
# replica, a MariaDB and a Valkey. The monitoring users are the ones from the README. Passes when:
#   - healthy databases raise no alert, and every dashboard query has data,
#   - each trouble raises its own alert, for the right database: lost primaries, late replicas, no free connections, an
#     open transaction, a deadlock, full memory, an exporter that is gone,
#   - after the repair every alert ends, and a database added later is watched without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/database-health-stack
I=ghcr.io/quenchworks/images
PG=$I/postgresql@sha256:6ed4f8df91a2ed3b1e3bc83792da2b9d36881020118300b840e5a410734c0c8d
MY=$I/mysql@sha256:c232c4832a1e2363772a4fc7a7a9213f23ac1e201612ca7dd038fa1514eecc69
MA=$I/mariadb@sha256:9dfdcac2df999478f6f5d6f3d03e5452fd80b4b26e6db8aafbfb75109a17dfe7
RE=$I/redis@sha256:12ff6b71027c248c11525731338b6d32405db51a0b52d8f8c2696d5db5bfff59
VK=$I/valkey@sha256:f02795f25a4a4968b4d01a4673000d3478ebb5321f278152f41a385c8e2b3f9c
fail() { echo "::error::$1"; exit 1; }

db() { # name, image, port, data directory, env (JSON), args or command (YAML fields)
  kubectl apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: StatefulSet
metadata: { name: $1 }
spec:
  serviceName: $1
  selector: { matchLabels: { app: $1 } }
  template:
    metadata: { labels: { app: $1 } }
    spec:
      terminationGracePeriodSeconds: 20
      securityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 }
      containers:
        - name: db
          image: "$2"
          env: $5
          ${6:-}
          ports: [{ containerPort: $3 }]
          readinessProbe: { tcpSocket: { port: $3 }, periodSeconds: 3 }
          volumeMounts: [{ name: data, mountPath: $4 }]
  volumeClaimTemplates:
    - metadata: { name: data }
      spec: { accessModes: [ReadWriteOnce], resources: { requests: { storage: 1Gi } } }
---
apiVersion: v1
kind: Service
metadata: { name: $1 }
spec: { selector: { app: $1 }, ports: [{ port: $3 }] }
Y
}
env() { echo "[{ name: $1, value: pw }${2:+, { name: $2, value: $3 \}}]"; }
pg() { kubectl exec "$1-0" -- env PGPASSWORD=pw psql -h 127.0.0.1 -U postgres -d postgres -v ON_ERROR_STOP=1 -Atc "$2"; }
my() { kubectl exec "$1-0" -- mysql -h127.0.0.1 -uroot -ppw -e "$2"; }
up() { for d in "$@"; do kubectl rollout status "statefulset/$d" --timeout=300s >/dev/null || { kubectl logs "$d-0" --tail=40; fail "$d did not start"; }; done; }

db pg "$PG" 5432 /var/lib/postgresql "$(env POSTGRES_PASSWORD PGDATA /var/lib/postgresql/data)"
db my "$MY" 3306 /var/lib/mysql "$(env MYSQL_ROOT_PASSWORD)"
db my-replica "$MY" 3306 /var/lib/mysql "$(env MYSQL_ROOT_PASSWORD)" 'args: ["--server-id=2"]'
db maria "$MA" 3306 /var/lib/mysql "$(env MARIADB_ROOT_PASSWORD)"
db re "$RE" 6379 /data '[]'
db re-replica "$RE" 6379 /data '[]' 'args: ["--port", "6379", "--bind", "0.0.0.0", "--protected-mode", "no", "--replicaof", "re", "6379", "--masterauth", "", "--dir", "/data"]'
db vk "$VK" 6379 /data '[]' 'args: ["--port", "6379", "--bind", "0.0.0.0", "--protected-mode", "no", "--dir", "/data"]'
kubectl patch statefulset re --type=json -p '[{"op":"add","path":"/spec/template/spec/containers/0/args","value":["--port","6379","--bind","0.0.0.0","--protected-mode","no","--dir","/data"]}]' >/dev/null
up pg my my-replica maria re re-replica vk
# a first start ends its setup server and starts again
sleep 10; for i in $(seq 1 30); do pg pg 'select 1' >/dev/null 2>&1 && my my 'select 1' >/dev/null 2>&1 && my my-replica 'select 1' >/dev/null 2>&1 && break; sleep 3; done

pg pg "CREATE USER monitor WITH PASSWORD 'choose-one'"; pg pg "GRANT pg_monitor TO monitor"
pg pg "CREATE USER rep REPLICATION PASSWORD 'rep'"
kubectl exec pg-0 -- sh -c 'echo "host replication rep all scram-sha-256" >> /var/lib/postgresql/data/pg_hba.conf'; pg pg "SELECT pg_reload_conf()" >/dev/null
db pg-replica "$PG" 5432 /var/lib/postgresql '[{ name: PGPASSWORD, value: rep }]' 'command: [sh, -c, "[ -f /var/lib/postgresql/data/PG_VERSION ] || pg_basebackup -h pg -U rep -D /var/lib/postgresql/data -R -X stream || exit 1; chmod 700 /var/lib/postgresql/data; exec postgres -D /var/lib/postgresql/data -c unix_socket_directories=/tmp -c listen_addresses=*"]'
readme() { sed -n "/^$1/,/^\`\`\`$/p" "$chart/README.md" | sed -n '/^```sql/,/^```$/p' | sed '/^```/d'; }
mysql_user="$(readme 'MySQL and MariaDB\.')"; grep -q 'GRANT PROCESS' <<<"$mysql_user" || fail "the README has no MySQL user"
my my "$mysql_user CREATE USER 'rep'@'%' IDENTIFIED BY 'rep'; GRANT REPLICATION SLAVE ON *.* TO 'rep'@'%';" 2>&1 | grep -v Warning || true
kubectl exec maria-0 -- mariadb -h127.0.0.1 -uroot -ppw -e "$mysql_user GRANT SLAVE MONITOR ON *.* TO 'monitor'@'%';"
# the replica copies the user "monitor" from its primary
my my-replica "CHANGE REPLICATION SOURCE TO SOURCE_HOST='my', SOURCE_USER='rep', SOURCE_PASSWORD='rep', GET_SOURCE_PUBLIC_KEY=1, SOURCE_CONNECT_RETRY=5, SOURCE_RETRY_COUNT=100000; START REPLICA" 2>&1 | grep -v Warning || true
acl() { kubectl exec "$1-0" -- "$2" ACL SETUSER monitor on '>choose-one' '~*' -@all +ping +info '+config|get' +client +latency +slowlog +dbsize; }
acl re redis-cli; acl re-replica redis-cli; acl vk valkey-cli
up pg-replica

kubectl create secret generic monitor --from-literal=password=choose-one >/dev/null
helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.transactionMinutes=1)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 6 ] || fail "expected six images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

kubectl port-forward svc/database-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.database//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected alerts
  local end=$((SECONDS+$1)) got="" w; w="$(printf '%s\n' "${@:2}" | LC_ALL=C sort)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$w" ] && { echo "alerts:" ${got:-none}; return 0; }; sleep 5
  done
  echo "expected: $w"; echo "got: $got"; kubectl get pods; return 1
}

all=8
end=$((SECONDS+300)); until [ "$(q 'count(pg_up == 1 or mysql_up == 1 or redis_up == 1)' | jq -r '.data.result[0].value[1]//0')" = $all ]; do
  [ $SECONDS -lt $end ] || { q 'pg_up or mysql_up or redis_up' | jq -c '.data.result[]|[.metric.database,.value[1]]'; fail "a README user cannot log in"; }; sleep 5; done
sleep 90; want 60 "" || fail "a healthy database raised an alert"
n=0
while IFS= read -r e; do
  e="${e//\$database/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/databases | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 12 ] || fail "$n dashboard queries, expected 12"
echo "$n dashboard queries have data"

echo "--- the primaries are gone, and one exporter"
kubectl scale statefulset pg my re --replicas=0 >/dev/null; kubectl scale deployment database-sessions --replicas=0 >/dev/null
want 900 DatabaseDown/{shop,orders,cache} ReplicationStopped/{shop,orders,cache}-replica DatabaseNotWatched/sessions || fail "lost primaries: the wrong alerts"
kubectl scale statefulset pg my re --replicas=1 >/dev/null; kubectl scale deployment database-sessions --replicas=1 >/dev/null
up pg my re; acl re redis-cli
want 900 "" || fail "the alerts did not end after the primaries came back"

echo "--- late replicas, no free connections, an open transaction, a deadlock, full memory"
pg pg "CREATE TABLE t(i int)"; pg pg "INSERT INTO t VALUES (1),(2)"; sleep 3
pg pg-replica "SELECT pg_wal_replay_pause()"; pg pg "INSERT INTO t VALUES (3)"
my my-replica "STOP REPLICA; CHANGE REPLICATION SOURCE TO SOURCE_DELAY=7200; START REPLICA" 2>&1 | grep -v Warning || true
my my "CREATE DATABASE later" 2>&1 | grep -v Warning || true
kubectl exec maria-0 -- mariadb -h127.0.0.1 -uroot -ppw -e "SET GLOBAL max_connections=20"
for i in $(seq 1 17); do kubectl exec maria-0 -- mariadb -h127.0.0.1 -uroot -ppw -e "DO SLEEP(3600)" >/dev/null 2>&1 & done
used="$(kubectl exec re-0 -- redis-cli info memory | tr -d '\r' | awk -F: '$1=="used_memory"{print $2}')"
kubectl exec re-0 -- redis-cli config set maxmemory $((used*103/100)) >/dev/null
pg pg "BEGIN; INSERT INTO t VALUES (4); SELECT pg_sleep(3600); COMMIT" >/dev/null 2>&1 &
for k in "1 2" "2 1"; do set -- $k; pg pg "BEGIN; UPDATE t SET i=i WHERE i=$1; SELECT pg_sleep(4); UPDATE t SET i=i WHERE i=$2; COMMIT" >/dev/null 2>&1 & done
want 1200 ReplicaBehind/{shop,orders}-replica ConnectionsAlmostFull/wiki LongTransaction/shop Deadlocks/shop MemoryAlmostFull/cache || fail "troubles: the wrong alerts"

echo "--- repaired"
pg pg-replica "SELECT pg_wal_replay_resume()"; pg pg "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE query LIKE '%pg_sleep(3600)%' AND pid <> pg_backend_pid()" >/dev/null
my my-replica "STOP REPLICA; CHANGE REPLICATION SOURCE TO SOURCE_DELAY=0; START REPLICA" 2>&1 | grep -v Warning || true
kubectl exec maria-0 -- mariadb -h127.0.0.1 -uroot -ppw -e "SET GLOBAL max_connections=151"
kubectl exec re-0 -- redis-cli config set maxmemory 0 >/dev/null
want 1500 "" || fail "the alerts did not end after the repair"

before="$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set-json 'databases=[{"name":"late","type":"redis","address":"vk:6379"},{"name":"wrong","type":"postgresql","address":"pg:5432","username":"nobody","existingSecret":"monitor"}]' --wait --timeout 10m >/dev/null
want 900 DatabaseDown/wrong || fail "a new database is not watched"
[ "$(q 'count(redis_up{database="late"} == 1)' | jq -r '.data.result[0].value[1]//0')" = 1 ] || fail "the new database has no data"
[ "$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
echo "database-health-stack gate passed"
