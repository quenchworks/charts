#!/usr/bin/env bash
# Install gate of the zigbee2mqtt chart: a broker with a password and a simulated radio (OpenThread RCP firmware on TCP),
# then the network, the token, and the same network key after an upgrade. Usage: CHART_DIR=... gate-zigbee2mqtt.sh
set -eo pipefail
MOSQUITTO="${MOSQUITTO:-ghcr.io/quenchworks/images/mosquitto:2.1.4}"
IMAGE="$(helm template x "$CHART_DIR" -f "$CHART_DIR/ci/default-values.yaml" | awk '/^ +image:/{gsub(/"/,"",$2); print $2; exit}')"

kubectl apply -f - <<EOF
apiVersion: v1
kind: ConfigMap
metadata: { name: gate }
data:
  mosquitto.conf: |
    listener 1883
    allow_anonymous false
    password_file /tmp/passwd
    log_dest stdout
  radio.js: |
    const {encodeSpinelFrame, decodeSpinelFrame} = require("/app/node_modules/zigbee-on-host/dist/spinel/spinel.js");
    const values = {1: [4, 3], 2: [...Buffer.from("QUENCH-RCP/1.0; SIM; Jan 1 2026\\0")], 3: [3], 36: [181], 37: [5], 38: [160], 39: [156]};
    require("node:net").createServer((s) => {
      let buf = Buffer.alloc(0);
      s.on("error", () => {});
      s.on("data", (d) => {
        buf = Buffer.concat([buf, d]);
        for (;;) {
          while (buf[0] === 126 && buf[1] === 126) buf = buf.subarray(1);
          const end = buf.indexOf(126, 1);
          if (end < 0) return;
          const f = decodeSpinelFrame(buf.subarray(0, end + 1));
          buf = buf.subarray(end + 1);
          const send = (tid, p) => s.write(encodeSpinelFrame({header: {tid, nli: 0, flg: 2}, commandId: 6, payload: Buffer.from(p)}));
          if (f.commandId === 1) { send(0, [0, 114]); continue; }
          if (f.commandId === 3) {
            if (f.payload[0] === 113) send(f.header.tid, [0, 0]); else send(f.header.tid, f.payload);
            continue;
          }
          // the two API version numbers have a two-byte property id
          const id = f.payload[0] & 128 ? (f.payload[0] & 127) | (f.payload[1] << 7) : f.payload[0];
          const v = id === 176 ? [10] : id === 177 ? [4] : values[id] ?? [0];
          send(f.header.tid, [...f.payload, ...v]);
        }
      });
    }).listen(6638, () => console.log("radio ready"));
---
apiVersion: v1
kind: Pod
metadata: { name: gate-mqtt, labels: { gate: mqtt } }
spec:
  securityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 }
  volumes:
    - { name: conf, configMap: { name: gate } }
    - { name: tmp, emptyDir: {} }
  initContainers:
    - name: password
      image: $MOSQUITTO
      command: [mosquitto_passwd, -b, -c, /tmp/passwd, zigbee, Quench-CI-Mqtt-2026]
      volumeMounts: [{ name: tmp, mountPath: /tmp }]
  containers:
    - name: mosquitto
      image: $MOSQUITTO
      command: [mosquitto, -c, /conf/mosquitto.conf]
      volumeMounts: [{ name: conf, mountPath: /conf }, { name: tmp, mountPath: /tmp }]
---
apiVersion: v1
kind: Pod
metadata: { name: gate-radio, labels: { gate: radio } }
spec:
  volumes: [{ name: conf, configMap: { name: gate } }]
  containers:
    - name: radio
      image: $IMAGE
      command: [/usr/bin/node, /conf/radio.js]
      volumeMounts: [{ name: conf, mountPath: /conf }]
---
apiVersion: v1
kind: Service
metadata: { name: gate-mqtt }
spec: { selector: { gate: mqtt }, ports: [{ port: 1883 }] }
---
apiVersion: v1
kind: Service
metadata: { name: gate-radio }
spec: { selector: { gate: radio }, ports: [{ port: 6638 }] }
EOF
kubectl wait pod/gate-mqtt pod/gate-radio --for=condition=Ready --timeout=180s
helm install rtest "$CHART_DIR" -f "$CHART_DIR/ci/default-values.yaml" --wait --timeout 8m

topic() { kubectl exec gate-mqtt -- mosquitto_sub -h 127.0.0.1 -u zigbee -P Quench-CI-Mqtt-2026 -t "zigbee2mqtt/$1" -C 1 -W 20; }
node() { kubectl exec deploy/rtest-zigbee2mqtt -- /usr/bin/node -e "$1"; }
network() { topic bridge/info | jq -ec '.network'; }
key() { node 'const c=require("node:fs").readFileSync("/app/data/configuration.yaml","utf8");console.log(require("node:crypto").createHash("sha256").update(c.match(/network_key:[^a-z]+/)[0]).digest("hex"))'; }
# the first message on the web page's socket, through the Service
page() { node "const w=new WebSocket('ws://rtest-zigbee2mqtt:8080/api$1');w.onmessage=()=>{console.log('answers');process.exit()};w.onclose=()=>{console.log('refused');process.exit()};setTimeout(()=>{console.log('nothing');process.exit()},10000)"; }
token() { kubectl get secret rtest-zigbee2mqtt -o jsonpath='{.data.auth-token}' | base64 -d; }

[ "$(topic bridge/state | jq -r .state)" = online ] || { echo "not online on MQTT"; exit 1; }
before="$(network)"; key="$(key)"; tok="$(token)"; [ "${#tok}" = 32 ]
echo "network: $before"
[ "$(page '')" != answers ] || { echo "the web page answers without a token"; exit 1; }
[ "$(page '?token=wrong')" != answers ] || { echo "the web page takes any token"; exit 1; }
[ "$(page "?token=$tok")" = answers ] || { echo "the web page refuses its own token"; exit 1; }

helm upgrade rtest "$CHART_DIR" -f "$CHART_DIR/ci/default-values.yaml" --set homeassistant.enabled=true --wait --timeout 5m
[ "$(token)" = "$tok" ] || { echo "the upgrade changed the token"; exit 1; }
[ "$(key)" = "$key" ] || { echo "the upgrade changed the network key"; exit 1; }
[ "$(network)" = "$before" ] || { echo "the upgrade changed the network"; exit 1; }
topic bridge/info | jq -e '.config.homeassistant.enabled' >/dev/null || { echo "the upgrade did not change the setting"; exit 1; }
echo "zigbee2mqtt: network formed on a simulated radio, broker password, token, same network after an upgrade: ok"
