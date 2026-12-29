# Quenchworks Semaphore UI

Hardened [Semaphore UI](https://github.com/semaphoreui/semaphore), a web UI and API for running
Ansible playbooks, OpenTofu and shell tasks with projects, inventories, key stores, schedules
and run history. The image is the community build from source with its Vue UI embedded, plus Ansible
and OpenTofu from the QuenchWorks packages, bash, rsync, sshpass, git and an SSH client. It has no `terraform`
(its licence is not open source): choose an OpenTofu template instead. It runs as uid 1001 and is CVE-gated at
build, cosign-signed and pinned by digest.

## Install

```bash
helm install ops oci://ghcr.io/quenchworks/charts/semaphore
kubectl get secret ops-semaphore -o jsonpath='{.data.admin-password}' | base64 -d
```

An init container creates the admin on the first start. The Secret also holds the session cookie keys
and the key that encrypts stored credentials; it has `helm.sh/resource-policy: keep`, because stored
keys cannot be read without it.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.username`, `admin.name`, `admin.email` | `admin`, `Admin`, `admin@example.com` | The first admin |
| `admin.existingSecret` | `""` | A Secret with `admin-password`, `cookie-hash`, `cookie-encryption`, `access-key-encryption` |
| `externalAdmin.email`, `.username`, `.name` | `""` | An admin who signs in with OpenID Connect or LDAP |
| `persistence.size` | `5Gi` | The SQLite database volume |
| `tls.enabled` | `false` | Semaphore serves HTTPS on 3000 (existing Secret, cert-manager or a Helm-made CA) |
| `settings` | `{}` | More `SEMAPHORE_*` environment variables, with templates |

## Sign in with OpenID Connect

```yaml
settings:
  SEMAPHORE_WEB_ROOT: https://ops.example.com
  SEMAPHORE_OIDC_PROVIDERS: >-
    {"company": {"display_name": "Company account", "provider_url": "https://login.example.com/realms/company",
    "client_id": "semaphore", "client_secret_file": "/oidc/client-secret",
    "redirect_url": "https://ops.example.com/api/auth/oidc/company/redirect", "name_claim": "name", "require_verified_email": true}}
externalAdmin:
  email: you@example.com
extraVolumes:
  - { name: oidc, secret: { secretName: semaphore-oidc } }
extraVolumeMounts:
  - { name: oidc, mountPath: /oidc, readOnly: true }
```

Give the `redirect_url` to your provider too. Semaphore needs it here: without it the sign-in ends with "could not exchange authorization
code". Everybody else who signs in
gets an account without any project, until an admin adds them to one. An account with a password here is never taken over by a
sign-in from outside, so give `externalAdmin` another address than `admin`. [Ansible Stack](https://quench-works.com/charts/ansible-stack/)
installs this together with Keycloak.

## Tasks

A task template names a file in a Git repository. Repositories are checked out below `/tmp`, so they are gone after a restart: keep the state
of OpenTofu in a [remote backend](https://opentofu.org/docs/language/settings/backends/configuration/). Semaphore does not check the host
keys of your machines and Git servers.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/semaphore \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
