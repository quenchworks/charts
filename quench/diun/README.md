# Quenchworks Diun

Hardened [Diun](https://github.com/crazy-max/diun): watches the images your cluster runs and sends a message when a registry
has a new version of one. The image is built from source, runs as uid 1001 and is CVE-gated at build, cosign-signed and pinned
by digest.

Diun only tells you. It changes nothing: its rights end at reading Pods.

## Install

```yaml
config:
  notif:
    ntfy:
      endpoint: https://ntfy.example.com
      topic: images
```

```bash
helm install updates oci://ghcr.io/quenchworks/charts/diun -f my-values.yaml
kubectl exec deploy/updates-diun -- /usr/bin/diun notif test
```

The first check only learns what is there. Messages start with the next change; `config.watch.firstCheckNotif: true` sends one
for every image right away.

## Configuration

`config` is Diun's own `diun.yml` ([documentation](https://crazymax.dev/diun/config/)). Helm merges your keys with the
defaults. The chart puts it in a Secret, because it holds tokens and registry passwords.

| Key | Default | What it does |
|---|---|---|
| `config.watch.schedule` | every six hours | When to check |
| `config.providers.kubernetes.watchByDefault` | `true` | `false`: only Pods with the annotation `diun.enable: "true"` |
| `config.providers.kubernetes.namespaces` | `[]`, all | Names to watch only these, `"!name"` to leave one out |
| `config.notif` | none | Where to send: [mail, chat, webhook and more](https://crazymax.dev/diun/config/notif/) |
| `config.regopts` | none | Sign-in for private registries |
| `existingSecret` | empty | Your own Secret with the key `diun.yml` |
| `rbac.create` | `true` | A Role per named namespace, or one ClusterRole when none is named |
| `metrics.enabled` | `false` | Prometheus metrics on port 9090, without a sign-in |
| `persistence.enabled`, `persistence.size` | `true`, `1Gi` | Remember what was seen across restarts |

- **New versions, not only changed tags:** by default Diun watches the tag that a Pod uses. The Pod annotation
  `diun.watch_mode: semver` also looks for newer version numbers.
- **Tokens from another Secret:** every setting has a variable, for example `DIUN_NOTIF_NTFY_TOKEN`. Put them in a Secret and
  name it in `extraEnvVarsSecret`.
- **Docker Hub counts requests.** With many images from there, sign in with `config.regopts`.
- **The gRPC port** that the `diun` commands use has no sign-in. It listens only inside the Pod.

## Data

`helm uninstall` keeps the volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/diun \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
