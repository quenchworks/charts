# Quenchworks iot-stack

IoT data in one install: [Mosquitto](https://mosquitto.org/) as the MQTT broker,
[Node-RED](https://nodered.org/) for the flows that turn messages into data,
[InfluxDB](https://www.influxdata.com/) for time series, and [Grafana](https://grafana.com/) with
InfluxDB as its default datasource. All images are QuenchWorks builds: CVE-gated, pinned by digest
and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| Mosquitto 2.1.4 | mosquitto 1.0.2026121400 | `mosquitto`, MQTT on 1883 |
| Node-RED 5.0.10 | node-red 1.0.2026121400 | `node-red`, editor and API on 1880 |
| InfluxDB 2.9.1 | influxdb 1.0.2026121400 | `influxdb` on 8086, org `quench`, bucket `default` |
| Grafana 13.1.9 | grafana 1.0.2026121400 | `<release>-grafana`, datasource `InfluxDB` (uid `influxdb`, Flux) |

The stack wires them: Node-RED gets `INFLUX_URL` and `INFLUX_TOKEN` (from Secret `influxdb`, key
`admin-token`), and Grafana's provisioned datasource reads the same token from that Secret. The
fixed names (`fullnameOverride` on mosquitto, node-red and influxdb) are what those settings point
at, so keep them.

## Install

```sh
helm install iot oci://ghcr.io/quenchworks/charts/iot-stack -n iot --create-namespace --wait
kubectl -n iot port-forward svc/node-red 1880
```

Node-RED's user is `admin` with the password in Secret `node-red` key `password`. Grafana's is
`admin` with the password in Secret `iot-grafana` key `admin-password`.

## From MQTT to InfluxDB

Import this flow in Node-RED (menu, Import). It subscribes to `sensors/<name>/temp` and writes each
reading to InfluxDB with core nodes only:

```json
[
  {"id":"b1","type":"mqtt-broker","broker":"mosquitto","port":"1883","protocolVersion":"4"},
  {"id":"i1","type":"mqtt in","topic":"sensors/+/temp","qos":"0","datatype":"utf8","broker":"b1","wires":[["f1"]]},
  {"id":"f1","type":"function","func":"const s = msg.topic.split(\"/\")[1];\nmsg.url = env.get(\"INFLUX_URL\") + \"/api/v2/write?org=quench&bucket=default&precision=s\";\nmsg.headers = {Authorization: \"Token \" + env.get(\"INFLUX_TOKEN\"), \"Content-Type\": \"text/plain\"};\nmsg.payload = \"temp,sensor=\" + s + \" value=\" + Number(msg.payload);\nreturn msg;","outputs":1,"wires":[["h1"]]},
  {"id":"h1","type":"http request","method":"POST","ret":"txt","url":"","wires":[[]]}
]
```

Then `mosquitto_pub -h mosquitto.iot -t sensors/kitchen/temp -m 21.5` and query it in Grafana:

```flux
from(bucket: "default") |> range(start: -1h) |> filter(fn: (r) => r._measurement == "temp")
```

## Before you expose it

Mosquitto accepts anonymous clients by default, which suits a private network only. Set
`mosquitto.config.conf` to turn `allow_anonymous` off and add a password file or the TLS listener (see
the mosquitto chart). The InfluxDB token in Secret `influxdb` is the admin token; create a
write-only token for Node-RED once you go beyond a trial.

## Values

Each component is configured under its chart's key: `mosquitto`, `node-red`, `influxdb` and
`grafana`. `grafana.datasources` and `node-red.extraEnvVars` carry the stack's wiring, so add to
them rather than replace them.

## Release gate

The gate installs this stack into kind as one release and passes only when every image is a
QuenchWorks build, a Node-RED flow deployed through its admin API carries an MQTT message from
Mosquitto into InfluxDB using the stack's `INFLUX_URL` and `INFLUX_TOKEN`, and Grafana's InfluxDB
datasource returns the value.

The chart depends on the `quench-common`, `mosquitto`, `node-red`, `influxdb` and `grafana` charts
from `oci://ghcr.io/quenchworks/charts`.
