#!/usr/bin/env bash
# queue-health-stack gate, on the current kind cluster, with our own Kafka (3 brokers), RabbitMQ (3 nodes) and NATS
# charts as the servers. Passes when:
#   - healthy servers raise no alert, and every dashboard query has data,
#   - each trouble raises its own alert, for the right server: messages that nobody reads, too many of them, a missing
#     broker, blocked publishers. A dead-letter queue in ignoreQueues raises none,
#   - servers that are gone are noticed, although the NATS exporter keeps repeating its old numbers,
#   - after the repair every alert ends, and a server added later is watched without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/queue-health-stack
fail() { echo "::error::$1"; exit 1; }

for c in kafka rabbitmq nats; do helm dependency build "quench/$c" >/dev/null; done
helm install events quench/kafka -f quench/kafka/ci/default-values.yaml >/dev/null
helm install tasks quench/rabbitmq -f quench/rabbitmq/ci/default-values.yaml --set metrics.enabled=true >/dev/null
helm install jobs quench/nats -f quench/nats/ci/default-values.yaml --set networkPolicy.allowMonitoring=true >/dev/null
up() { for d in "$@"; do kubectl rollout status "statefulset/$d" --timeout=600s >/dev/null || { kubectl get pods; kubectl logs "$d-0" --tail=40; fail "$d did not start"; }; done; }
up events-kafka tasks-rabbitmq jobs-nats

pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true' EXIT
fwd() { kubectl port-forward "$1" "$2" >/dev/null 2>&1 & pfs+=($!); }
kf() { local c=$1; shift; kubectl exec -i events-kafka-0 -- env KAFKA_HEAP_OPTS=-Xmx128m "/opt/kafka/bin/$c.sh" --bootstrap-server events-kafka:9092 "$@"; }
rpw="$(kubectl get secret tasks-rabbitmq -o jsonpath='{.data.rabbitmq-password}' | base64 -d)"
rb() { curl -fsS --retry 8 --retry-all-errors --retry-delay 2 -u "user:$rpw" -H 'content-type: application/json' "$@"; }
# the smallest NATS client: make | pub N | ack N
cat > /tmp/nats.js <<'J'
const s = require('net').connect(14222, '127.0.0.1'); let buf = Buffer.alloc(0), n = 0; const wait = {};
s.on('data', d => { buf = Buffer.concat([buf, d]); let i;
  while ((i = buf.indexOf('\r\n')) >= 0) { const p = buf.subarray(0, i).toString().split(' ');
    if (p[0] === 'MSG') { const len = +p.at(-1); if (buf.length < i + 4 + len) return;
      wait[p[2]]?.({ body: buf.subarray(i + 2, i + 2 + len).toString(), reply: p.length > 4 ? p[3] : '' }); buf = buf.subarray(i + 4 + len); }
    else { if (p[0] === 'PING') s.write('PONG\r\n'); buf = buf.subarray(i + 2); } } });
s.write('CONNECT {"verbose":false}\r\n');
const req = (subject, o) => new Promise(r => { const id = ++n, b = typeof o === 'string' ? o : JSON.stringify(o); wait[id] = r;
  s.write(`SUB _I.${id} ${id}\r\nPUB ${subject} _I.${id} ${Buffer.byteLength(b)}\r\n${b}\r\n`); });
const ok = m => { if (JSON.parse(m.body).error) throw new Error(m.body); };
(async () => { const [, , cmd, k] = process.argv;
  if (cmd === 'make') { ok(await req('$JS.API.STREAM.CREATE.mails', { name: 'mails', subjects: ['mails.*'], storage: 'file' }));
    ok(await req('$JS.API.CONSUMER.DURABLE.CREATE.mails.worker', { stream_name: 'mails', config: { durable_name: 'worker', ack_policy: 'explicit' } })); }
  for (let i = 0; i < +k; i++) if (cmd === 'pub') ok(await req('mails.a', 'x'));
    else await req((await req('$JS.API.CONSUMER.MSG.NEXT.mails.worker', '1')).reply, '+ACK');
  console.log('nats', cmd, k || '', 'done'); process.exit(); })().catch(e => { console.error(e); process.exit(1); });
J
nc_() { timeout 120 node /tmp/nats.js "$@"; }

kf kafka-topics --create --topic orders --partitions 2 --replication-factor 3
seq 20 | kf kafka-console-producer --topic orders
kf kafka-console-consumer --topic orders --group billing --from-beginning --max-messages 20 --timeout-ms 60000 | tail -1
fwd svc/tasks-rabbitmq 15672:15672; fwd svc/jobs-nats 14222:4222; sleep 3
put() { rb -X PUT -d '{"durable":true}' "http://127.0.0.1:15672/api/queues/%2F/$1"; }
send() { for _ in 1 2 3; do rb -X POST -d "{\"properties\":{},\"routing_key\":\"$1\",\"payload\":\"x\",\"payload_encoding\":\"string\"}" http://127.0.0.1:15672/api/exchanges/%2F/amq.default/publish >/dev/null; done; }
put mail; put mail-dead-letter; send mail-dead-letter
nc_ make; nc_ pub 5; nc_ ack 5

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.notReadMinutes=2)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 5 ] || fail "expected five images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

fwd svc/queue-alertmanager 19093:9093
fwd svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')"
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.server//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected alerts
  local end=$((SECONDS+$1)) got="" w; w="$(printf '%s\n' "${@:2}" | LC_ALL=C sort)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$w" ] && { echo "alerts:" ${got:-none}; return 0; }; sleep 5
  done
  echo "expected: $w"; echo "got: $got"; kubectl get pods; return 1
}

end=$((SECONDS+300)); until [ "$(q 'count(server:answers == 1)' | jq -r '.data.result[0].value[1]//0')" = 3 ]; do
  [ $SECONDS -lt $end ] || { q 'server:answers' | jq -c '.data.result[]|[.metric.server,.value[1]]'; fail "a server is not watched"; }; sleep 5; done
sleep 240; want 60 "" || fail "a healthy server raised an alert"
[ "$(q 'queue:waiting{queue="mail-dead-letter"}' | jq -r '.data.result[0].value[1]//0')" = 3 ] || fail "the messages of a RabbitMQ queue are not counted"
n=0
while IFS= read -r e; do
  e="${e//\$server/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/queues | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 12 ] || fail "$n dashboard queries, expected 12"
echo "$n dashboard queries have data"

echo "--- nobody reads, one broker is gone, RabbitMQ has no room"
seq 7 | kf kafka-console-producer --topic orders; send mail; nc_ pub 150
kubectl scale statefulset events-kafka --replicas=2 >/dev/null
for i in 0 1 2; do kubectl exec "tasks-rabbitmq-$i" -- rabbitmqctl set_disk_free_limit 1000000000000000 >/dev/null; done
want 1500 NobodyReads/{events,tasks,jobs} TooManyWaiting/jobs ReplicasMissing/events PublishersBlocked/tasks || fail "troubles: the wrong alerts"

echo "--- repaired"
kubectl scale statefulset events-kafka --replicas=3 >/dev/null; up events-kafka
for i in 0 1 2; do kubectl exec "tasks-rabbitmq-$i" -- rabbitmqctl set_disk_free_limit 50MB >/dev/null; done
kf kafka-console-consumer --topic orders --group billing --max-messages 7 --timeout-ms 60000 | tail -1
rb -X DELETE http://127.0.0.1:15672/api/queues/%2F/mail/contents; nc_ ack 150
want 900 "" || fail "the alerts did not end after the repair"

echo "--- every server is gone"
kubectl scale statefulset events-kafka tasks-rabbitmq jobs-nats --replicas=0 >/dev/null
want 900 QueueServerDown/{events,tasks,jobs} || fail "servers are gone: the wrong alerts"
kubectl scale statefulset jobs-nats --replicas=1 >/dev/null; kubectl scale statefulset events-kafka --replicas=3 >/dev/null; up jobs-nats events-kafka
want 900 QueueServerDown/tasks || fail "the alerts did not end after the servers came back"

before="$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set-json 'servers=[{"name":"late","type":"nats","address":"jobs-nats-headless:8222"},{"name":"wrong","type":"rabbitmq","address":"nowhere:15692"}]' --wait --timeout 10m >/dev/null
want 900 QueueServerDown/wrong || fail "a new server is not watched"
[ "$(q 'server:answers{server="late"}' | jq -r '.data.result[0].value[1]//0')" = 1 ] || fail "the new server has no data"
[ "$(kubectl get pod rtest-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
echo "queue-health-stack gate passed"
