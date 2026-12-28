# marimo

[marimo](https://github.com/marimo-team/marimo) is a reactive Python notebook: cells rerun when the values they
read change, and each notebook is a plain `.py` file you can run as a script, import, or serve as an app. The image
is built by QuenchWorks from the 0.26.1 tag, CVE-gated, signed with cosign and pinned by digest.

## Install

```sh
helm install marimo oci://ghcr.io/quenchworks/charts/marimo
kubectl port-forward svc/marimo-marimo 8080:8080
```

marimo asks for the access token on the first visit. It is generated once and kept in the release Secret:

```sh
kubectl get secret marimo-marimo -o jsonpath='{.data.token}' | base64 -d
```

## How it runs

One pod runs `marimo edit /notebooks` on 8080 as uid 1001 with a read-only root filesystem. The notebooks live on
a PersistentVolume at `/notebooks`. The token reaches marimo as a file (`--token-password-file`), so it never shows
in the pod spec or the process list.

marimo runs every cell in the pod, so the token is the same as a shell in that pod: give it only to people you would
give `kubectl exec`, and keep the default NetworkPolicy. The server speaks plain HTTP; put an Ingress with TLS in
front before exposing it.

To serve one notebook read-only instead, as an app without the editor:

```yaml
command: ["run", "/notebooks/app.py"]
```

## Image notes

- The web UI is built from source with dompurify, mdast-util-to-hast, vega-util and css-what raised past their
  advisories.
- The GitHub Copilot language server is left out: it ships prebuilt binaries a scan cannot see into.
- Upstream's image starts with `--no-token`; this one does not.
- Packages a notebook imports beyond marimo's own (numpy, pandas, altair) are not in the image. Build your own image
  on top of this one, or point a notebook at a sandboxed environment.

## Values

| Key | Default | Meaning |
|---|---|---|
| `auth.token` | generated | Kept in the Secret (`token`). |
| `auth.existingSecret` | `""` | Your own Secret with key `token`. |
| `command` | `["edit", "/notebooks"]` | The marimo subcommand; the chart adds host, port, headless and the token file. |
| `env` | `{}` | Extra `MARIMO_*` settings. |
| `persistence.size` | `10Gi` | `/notebooks`. |
| `resources` | 100m / 256Mi requests, 2 / 2Gi limits | |
| `service.port` | `8080` | |
| `ingress.*` | off | |

## Verify the image

```sh
cosign verify ghcr.io/quenchworks/images/marimo \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
