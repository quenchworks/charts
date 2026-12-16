# Quenchworks Reposilite

Hardened [Reposilite](https://github.com/dzikoysk/reposilite), a lightweight Maven repository manager that hosts and
proxies Maven and Gradle artifacts, with a web UI and access tokens. CVE-gated, cosign-signed and pinned by digest. The
image runs the upstream release jar on openjdk-25-jre with no shell as uid 1001 on a read-only root filesystem.

## Install

```bash
helm install maven oci://ghcr.io/quenchworks/charts/reposilite
kubectl port-forward svc/maven-reposilite 8080
kubectl get secret maven-reposilite -o jsonpath='{.data.admin-secret}' | base64 -d
```

Open http://localhost:8080 and log in with the token name `admin` and that secret. The default repositories are
`releases`, `snapshots` and `private`. Deploy from Maven with a `<server>` entry whose username is the token name and
whose password is its secret.

## Tokens

`admin` is a temporary token with every permission, passed at startup from a Secret through an environment variable
(it never appears in the pod spec). Reposilite keeps it in memory only and recreates it on each start. Use it to create
persistent tokens with narrower routes in the UI, which live in the database on the data volume. Set
`admin.enabled=false` once you have your own.

## Configuration

| Key | Default | Description |
|---|---|---|
| `admin.enabled` | `true` | Pass a startup admin token |
| `admin.name` | `admin` | Its name |
| `admin.secret` | `""` | Its secret; generated and kept when empty |
| `admin.existingSecret` | `""` | Read the secret from this Secret (key `admin.existingSecretKey`) |
| `extraArgs` | `[]` | More reposilite arguments, e.g. `--database=...` for PostgreSQL or MySQL |
| `persistence.size` | `20Gi` | Data volume (configuration, database, repositories) |
| `service.port` | `8080` | HTTP Service port |

Repositories, proxies and storage providers are set in the UI (Settings), stored on the data volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/reposilite \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
