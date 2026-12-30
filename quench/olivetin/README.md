# Quenchworks OliveTin

Hardened [OliveTin](https://github.com/OliveTin/OliveTin): a web page with buttons that run the commands you defined, for
people who should not have a shell. The image is built from source, runs as uid 1001 and is CVE-gated at build,
cosign-signed and pinned by digest.

Everybody has to sign in. Upstream lets guests run every action unless you change that.

## Install

```bash
helm install buttons oci://ghcr.io/quenchworks/charts/olivetin -f my-values.yaml
kubectl get secret buttons-olivetin -o jsonpath='{.data.admin-password}' | base64 -d
```

A button that restarts one Deployment, and nothing else in the cluster:

```yaml
config:
  actions:
    - title: Restart the shop
      icon: restart
      exec: ["kubectl", "rollout", "restart", "deployment/shop"]
      onclick: execution-dialog
rbac:
  create: true
  rules:
    - apiGroups: [apps]
      resources: [deployments]
      resourceNames: [shop]
      verbs: [get, patch]
serviceAccount:
  automountServiceAccountToken: true
```

## Configuration

`config` is OliveTin's own `config.yaml` ([documentation](https://docs.olivetin.app)). Helm merges your keys with the
defaults, but replaces lists as a whole.

| Key | Default | What it does |
|---|---|---|
| `config` | sign-in required, one example action | Actions, dashboards, users, access rules |
| `auth.password`, `auth.existingSecret` | generated | Password of the user `admin` |
| `rbac.create`, `rbac.rules` | `false`, `[]` | What the commands may do with `kubectl` in this namespace |
| `serviceAccount.automountServiceAccountToken` | `false` | Gives `kubectl` its token |
| `persistence.enabled`, `persistence.size` | `true`, `1Gi` | Keep the history and the sessions across restarts |
| `ingress.enabled` | `false` | Publish the page. With TLS, set `config.security.forceSecureCookies: true` |
| `config.prometheus.enabled` | `false` | Metrics on `/metrics` of the same port, without a sign-in |

- **More users:** add them to `config.authLocalUsers.users`, together with `admin`. A password is an Argon2id hash. For
  sign-in through a provider, see `authOAuth2Providers` in OliveTin's documentation.
- **Tools for the commands:** bash, curl, git, jq, kubectl and ssh are in the image.
- **What a command can reach:** it runs in OliveTin's own container and as the same user. It sees the container's
  environment and the volume, sessions included. The password of `admin` is not in that environment, its hash is.
- **`exec` or `shell`:** with `exec` the arguments never pass through a shell. Use it for actions that take input.

## Data

`helm uninstall` keeps the volume and the Secret. A new install under the same name goes on with both.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/olivetin \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
