# Quenchworks Zigbee2MQTT

Hardened [Zigbee2MQTT](https://github.com/Koenkk/zigbee2mqtt): connects Zigbee lamps, sensors and switches to MQTT, without
the maker's cloud. The image is built from source, runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned by
digest.

The first start makes a network key of its own. The web page asks for a token, and upstream's setup page, which anybody could
use, stays closed.

## Install

You need an MQTT broker (our [Mosquitto chart](https://quench-works.com/charts/mosquitto/) is one) and a
[Zigbee radio](https://www.zigbee2mqtt.io/guide/adapters/).

A radio on the network:

```yaml
radio:
  address: tcp://10.0.0.20:6638
  adapter: ember
mqtt:
  server: mqtt://mosquitto:1883
```

A stick in a node's USB port:

```yaml
radio:
  device: /dev/serial/by-id/usb-ITead_Sonoff_Zigbee_3.0_USB_Dongle_Plus-if00-port0
  adapter: zstack
nodeSelector:
  kubernetes.io/hostname: node-with-the-stick
mqtt:
  server: mqtt://mosquitto:1883
```

```bash
helm install zigbee oci://ghcr.io/quenchworks/charts/zigbee2mqtt -f my-values.yaml
kubectl get secret zigbee-zigbee2mqtt -o jsonpath='{.data.auth-token}' | base64 -d
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `radio.address` | empty | Radio on the network, `tcp://host:port` |
| `radio.device` | empty | Radio on the node, `/dev/serial/by-id/...` |
| `radio.adapter` | empty, required | `ember`, `zstack`, `deconz`, `zigate`, `zboss` or `zoh` |
| `radio.deviceGroup` | `20` | Group that owns the device on the node |
| `mqtt.server` | empty, required | For example `mqtt://mosquitto:1883` |
| `mqtt.baseTopic` | `zigbee2mqtt` | First part of every topic |
| `mqtt.user`, `mqtt.password` | empty | Sign-in at the broker |
| `auth.token`, `auth.existingSecret` | generated | Token of the web page (`auth-token`); the Secret also holds `mqtt-password` |
| `frontend.enabled` | `true` | The web page, its Service and ingress |
| `homeassistant.enabled` | `false` | Announce the devices to Home Assistant |
| `persistence.enabled`, `persistence.size` | `true`, `1Gi` | Keep devices, names and the network key |

- **Every other setting** has a variable for `extraEnvVars`: `advanced.channel` is `ZIGBEE2MQTT_CONFIG_ADVANCED_CHANNEL`.
  Choose the channel before you pair devices. These variables win over what you change on the web page.
- **A USB stick makes the container privileged.** Kubernetes gives a container no device otherwise. The process stays uid
  1001. A radio on the network does not need this.
- **Health:** the page opens when the Zigbee network is up, and the probes check it. With `frontend.enabled: false` there is
  no probe; the process ends when it loses the radio.

## Data

`helm uninstall` keeps the volume and the Secret. The network key is on the volume: without it every device has to be paired
again, so back it up.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/zigbee2mqtt \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
