# Quenchworks go2rtc

Hardened [go2rtc](https://github.com/AlexxIT/go2rtc): it takes the streams of your cameras (RTSP, WebRTC, HomeKit, RTMP and more) and
gives them to browsers and recorders in the format that each can play. The image is one binary built from source, with ffmpeg beside it.
It runs as uid 1001, is CVE-gated at build, cosign-signed and pinned by digest.

## Install

Put the passwords of the cameras in a Secret, and name the cameras in your values:

```bash
kubectl create namespace cameras
kubectl create secret generic camera-logins -n cameras --from-literal=GARDEN_PASSWORD='...'
helm install cams oci://ghcr.io/quenchworks/charts/go2rtc -n cameras -f values.yaml
kubectl get secret -n cameras cams-go2rtc -o jsonpath='{.data.password}' | base64 -d
```

```yaml
# values.yaml
streams:
  garden: rtsp://viewer:${GARDEN_PASSWORD}@192.168.1.20/stream1
extraEnvVarsSecret: camera-logins
```

The web page is on the Service `cams-go2rtc`, port 1984. Sign in as `admin` with that password. A recorder reads
`rtsp://admin:<password>@cams-go2rtc:8554/garden`.

## What is locked

In go2rtc itself the web page, the API and RTSP are open to everybody who reaches the port, and its API can start any program. Here:

- **A password from the first start** on the web page, the API and RTSP. The image does not start without one.
- **`exec` and `echo` sources may start ffmpeg only.** Whoever has the password cannot change that on the web page. To allow another
  program, set `config.exec.allow_paths`.
- **Other websites cannot write** with the password that your browser has saved. `config.api.origin: "*"` turns this off.

The password travels with each request, so use `tls.enabled` or an Ingress with TLS. RTSP is not encrypted. go2rtc does not ask a
client on the Pod's own loopback address for the RTSP password: a service mesh sidecar connects from there, so leave port 8554 out of
the mesh.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `streams` | `{}` | Your cameras, name to source or to a list of sources |
| `auth.username`, `auth.password` | `admin`, generated | The login of the web page, API and RTSP |
| `config` | `{}` | More of [go2rtc.yaml](https://github.com/AlexxIT/go2rtc#configuration) |
| `extraEnvVarsSecret` | `""` | A Secret whose keys you can use as `${NAME}` in `streams` and `config` |
| `webrtc.candidates` | `[]` | The addresses at which browsers reach port 8555 |
| `webrtc.service.type` | `ClusterIP` | How port 8555 (TCP and UDP) leaves the cluster |
| `persistence.size` | `100Mi` | What people add on the web page, in `/config/go2rtc.yaml` |
| `tls.enabled` | `false` | HTTPS on 1984 (existing Secret, cert-manager or a Helm-made CA) |

`streams` and `config` win over the file that the web page writes.

## WebRTC from outside

Browsers get the video over HTTP (MSE or MP4) without any setup, through your Ingress. WebRTC has less delay, and needs its own port. Give
the Service an address and tell go2rtc which one it is:

```yaml
webrtc:
  candidates: ["203.0.113.10:8555"]
  service:
    type: LoadBalancer
```

The load balancer has to pass TCP and UDP on one address. With `type: NodePort`, set `webrtc.service.nodePort` and use
the same number in `candidates`.

## Not included

- **Drivers for hardware video, ffplay, ALSA plugins and Python.** ffmpeg works on the CPU, about one core per converted stream. Ask the camera
  for H.264 and nothing has to be converted.
- **HomeKit and camera discovery** need multicast on the network of the cameras, which a Pod does not see. Name the cameras by address.
- The page that edits the config loads its editor from cdn.jsdelivr.net, as upstream does.

## Uninstall

`helm uninstall` leaves the volume and the password in place, so a new install under the same name goes on with them.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/go2rtc \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
