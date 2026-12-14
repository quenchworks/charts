#!/usr/bin/env bash
# iot-stack install gate. Installs the umbrella as one release into the current kind cluster and
# passes only when:
#   - every image is a QuenchWorks build,
#   - a Node-RED flow, deployed through its admin API, carries an MQTT message from Mosquitto
#     into InfluxDB using the INFLUX_URL and INFLUX_TOKEN the stack sets,
#   - Grafana's provisioned InfluxDB datasource returns that value.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=iot rel=iot

helm dependency build quench/iot-stack >/dev/null
helm install "$rel" quench/iot-stack -n "$ns" --create-namespace --wait --timeout 10m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
kubectl -n "$ns" port-forward svc/node-red 1880:1880 >/tmp/pf-nr.log 2>&1 & pids+=($!)
kubectl -n "$ns" port-forward svc/"$rel"-grafana 3000:3000 >/tmp/pf-g.log 2>&1 & pids+=($!)
sleep 5

# 1. deploy a flow: mqtt in -> line protocol -> http request to InfluxDB's write API
nrpw="$(kubectl -n "$ns" get secret node-red -o jsonpath='{.data.password}' | base64 -d)"
tok="$(curl -fsS http://127.0.0.1:1880/auth/token --data-urlencode client_id=node-red-admin \
  --data-urlencode grant_type=password --data-urlencode scope='*' \
  --data-urlencode username=admin --data-urlencode "password=$nrpw" | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')"
[ -n "$tok" ] || { echo "Node-RED admin login failed"; exit 1; }
flow='[
 {"id":"t1","type":"tab","label":"gate"},
 {"id":"b1","type":"mqtt-broker","broker":"mosquitto","port":"1883","clientid":"","protocolVersion":"4"},
 {"id":"i1","type":"mqtt in","z":"t1","topic":"sensors/+/temp","qos":"0","datatype":"utf8","broker":"b1","wires":[["f1"]]},
 {"id":"f1","type":"function","z":"t1","func":"const s = msg.topic.split(\"/\")[1];\nmsg.url = env.get(\"INFLUX_URL\") + \"/api/v2/write?org=quench&bucket=default&precision=s\";\nmsg.headers = {Authorization: \"Token \" + env.get(\"INFLUX_TOKEN\"), \"Content-Type\": \"text/plain\"};\nmsg.payload = \"temp,sensor=\" + s + \" value=\" + Number(msg.payload);\nreturn msg;","outputs":1,"wires":[["h1"]]},
 {"id":"h1","type":"http request","z":"t1","method":"POST","ret":"txt","url":"","wires":[[]]}
]'
code="$(curl -s -o /tmp/nr-deploy.out -w '%{http_code}' -X POST http://127.0.0.1:1880/flows \
  -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' -H 'Node-RED-Deployment-Type: full' -d "$flow")"
[ "$code" = 204 ] || [ "$code" = 200 ] || { echo "flow deploy returned $code: $(cat /tmp/nr-deploy.out)"; exit 1; }
echo "Node-RED flow deployed"

# 2. publish readings until one reaches InfluxDB through Grafana's datasource
gpw="$(kubectl -n "$ns" get secret "$rel"-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
q='{"queries":[{"refId":"A","datasource":{"uid":"influxdb"},"query":"from(bucket: \"default\") |> range(start: -1h) |> filter(fn: (r) => r._measurement == \"temp\" and r.sensor == \"gate\")"}],"from":"now-1h","to":"now"}'
res=""
for _ in $(seq 1 30); do
  kubectl -n "$ns" exec deploy/mosquitto -- mosquitto_pub -h 127.0.0.1 -p 1883 -t sensors/gate/temp -m 21.5
  sleep 4
  res="$(curl -s -u "admin:$gpw" -H 'Content-Type: application/json' http://127.0.0.1:3000/api/ds/query -d "$q" || true)"
  grep -q '21.5' <<<"$res" && break
done
grep -q '21.5' <<<"$res" || { echo "the reading never reached Grafana: $res"; kubectl -n "$ns" logs deploy/node-red --tail=40 || true; exit 1; }
echo "grafana datasource influxdb: temp,sensor=gate value=21.5"

echo "iot-stack: MQTT -> Mosquitto -> Node-RED -> InfluxDB -> Grafana datasource: ok"
