# Quenchworks HexStrike AI

Hardened [HexStrike AI](https://github.com/0x4m4/hexstrike-ai), an MCP server that gives AI agents
security tools behind one API: the server runs the tools, and the MCP client (`hexstrike-mcp`, in the
same image) connects an agent to it. **For authorized testing only.**

Upstream serves its command API with no authentication. This image is patched: every `/api/*` call
needs `Authorization: Bearer <token>`, the server refuses to listen off loopback without a token, the
Werkzeug debugger stays on loopback, and it can serve TLS. The chart generates the token and by
default lets only pods in the release's namespace connect.

Bundled tools: sqlmap, exiftool, checksec, curl and jq (Wolfi packages with OSI licences that
pass the CVE gate). HexStrike reports the others as missing; build a derived image to add more. Nuclei
is not included (Wolfi's build links x/crypto/openpgp, GO-2026-5932). The browser agent (Chromium)
and the pwntools/angr binary-analysis paths are not included.

## Install

```bash
helm install hex oci://ghcr.io/quenchworks/charts/hexstrike-ai
export HEXSTRIKE_API_TOKEN=$(kubectl get secret hex-hexstrike-ai -o jsonpath='{.data.token}' | base64 -d)
```

An MCP client in the same namespace:

```bash
hexstrike-mcp --server http://hex-hexstrike-ai:8888
```

## Configuration

| Key | Default | What it does |
|---|---|---|
| `apiToken`, `existingSecret` | `""` | The bearer token, or a Secret with key `token` (empty: generated) |
| `networkPolicy.allowExternal` | `false` | `false`: only pods in the namespace may connect; add peers with `networkPolicy.extraFrom` |
| `extraEnv` | `[]` | More environment, e.g. tool API keys |
| `tls.enabled` | `false` | HTTPS on 8888 (existing Secret, cert-manager or a Helm-made CA); point the client at it with `REQUESTS_CA_BUNDLE` |
| `resources.limits` | `2` CPU, `1Gi` | Scans run inside the pod |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/hexstrike-ai \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
