# Quenchworks Rauthy

Hardened [Rauthy](https://github.com/sebadob/rauthy), a small OpenID Connect and OAuth provider written in Rust, with
passkeys, an admin UI and its own login pages. The image is built from source with its WebAssembly and web UI, runs as
uid 1001 on a read-only root filesystem, is CVE-gated at build, cosign-signed and pinned by digest.

There is no database to run: Rauthy keeps its data in an embedded one (Hiqlite) on the chart's volume. Upstream has no
Helm chart; this one follows its Kubernetes guide for a single instance.

## Install

```bash
helm install rauthy oci://ghcr.io/quenchworks/charts/rauthy -n rauthy --create-namespace \
  --set publicUrl=https://auth.example.com --set admin.email=you@example.com
kubectl get secret -n rauthy rauthy -o jsonpath='{.data.admin-password}' | base64 -d
```

Point your ingress at the Service `rauthy-rauthy`, port 8080, open `https://auth.example.com/auth/v1/admin` and sign
in with that email and password. The chart makes this account on the first start, so there is no open setup page.
Rauthy wants a passkey as a second factor before it opens the admin pages.

Without `publicUrl` it works on `http://localhost:8080` over a port-forward, for a first look.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `publicUrl` | `http://localhost:8080` | The address people open: issuer in every token and passkey domain. Set it before the first sign-in; changing its host later breaks registered passkeys |
| `trustedProxies` | the private ranges | With an https `publicUrl`, the source ranges Rauthy answers. It believes their `X-Forwarded-For`, so narrow it to your ingress controller |
| `admin.email`, `admin.password` | `admin@example.com`, generated | The first admin. Used on the first start only |
| `secrets.existingSecret` | `""` | Your own Secret with `enc-keys`, `enc-key-active`, `secret-raft`, `secret-api` and `admin-password` |
| `settings` | `{}` | More Rauthy settings as [environment variables](https://sebadob.github.io/rauthy/config/config.html); these win over what the chart sets |
| `extraEnvVarsSecret` | `""` | A Secret with sensitive settings such as `SMTP_PASSWORD` |
| `persistence.size` | `2Gi` | The database and its daily local backups |

**Mail:** password resets and new accounts need it. Set `SMTP_URL`, `SMTP_USERNAME` and `SMTP_FROM` in `settings` and
`SMTP_PASSWORD` through `extraEnvVarsSecret`.

**Back up two things:** the volume and the Secret. Without `enc-keys` the stored client secrets and signing keys
cannot be read.

**One replica.** Rauthy can run as a cluster of three; this chart does not set that up.

**Passkey models:** the image has no copy of the FIDO metadata list, which upstream downloads while it builds. Rauthy
fetches the list itself when you turn on checks for passkey models, and passkeys work without it.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/rauthy \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
