# Quenchworks Gitea

Hardened [Gitea](https://about.gitea.com/), a lightweight self-hosted Git service,
on a minimal, nonroot, CVE-gated image pinned by digest. The Go backend is built from
the official release source (the prebuilt Vue web assets ship inside it, so no Node
build), and runs on a read-only root filesystem as a StatefulSet. The web UI + API +
git-over-HTTP are on port `3000`; git-over-SSH is on the unprivileged port `2222`.

Gitea keeps its repository data on disk (repos, LFS, attachments, the host SSH key);
all relational state lives in **PostgreSQL**. This chart bundles the Quenchworks
PostgreSQL chart by default and can also point at an external database.

## Install

```bash
# self-contained: bundles in-cluster PostgreSQL with a generated password
helm install git oci://ghcr.io/quenchworks/charts/gitea
```

An admin user is created idempotently on first boot. Its password is stored in a
Secret (generated if you do not supply one).

## Connect

```bash
# admin password
kubectl get secret git-gitea -o jsonpath="{.data.admin-password}" | base64 -d

# reach the web UI
kubectl port-forward svc/git-gitea 3000:3000
# open http://127.0.0.1:3000/  (user: gitea_admin)
```

Authenticate the admin via the API (basic auth):

```bash
curl -fsS -u "gitea_admin:<password>" http://127.0.0.1:3000/api/v1/user
# -> JSON describing the admin user
```

Health check:

```bash
curl -fsS http://127.0.0.1:3000/api/healthz
# -> {"status":"pass", ...}
```

## Clone

```bash
# over HTTP
git clone http://127.0.0.1:3000/gitea_admin/<repo>.git

# over SSH (port 2222, since uid 1001 cannot bind the privileged port 22)
git clone ssh://git@<host>:2222/gitea_admin/<repo>.git
```

## Upgrading to Gitea 29 (chart 1.5)

Back up the database and the `/data` volume first: the database is migrated on start and
Gitea does not support going back.

- **The lists of allowed hosts became rules.** `ALLOWED_HOST_LIST` still works and logs a warning, but Gitea does not
  start when it stands next to an `[egress]` section. Move all of it at once, see below.
- **Access tokens in the URL are refused.** Send them in the `Authorization` header.
- **The API lists only open pull requests** when the request names no state.
- **Gone:** adopting repositories from disk, migrating from a local path, SSH keys of type DSA, and Git over plain
  ("dumb") HTTP.

Coming from Gitea 27 or older, Actions runs older than 400 days are deleted with their logs and artifacts. Set
`RUN_RETENTION_DAYS` to `0` to keep them all.

## Sign-in with Keycloak or another provider

Make a client in your provider with the redirect address `https://git.example.com/user/oauth2/sso/callback`, and a Secret with
its secret. The chart adds the provider to Gitea and updates it at every start:

```yaml
server:
  rootUrl: https://git.example.com/
oauth:
  enabled: true
  name: sso
  autoDiscoverUrl: https://login.example.com/realms/main/.well-known/openid-configuration
  clientId: gitea
  existingSecret: gitea-oauth          # key client-secret
  groupClaim: groups
  adminGroup: git-admins
  groupTeamMap: { developers: { my-org: [Developers] } }
config:
  oauth2_client: { ENABLE_AUTO_REGISTRATION: "true" }   # make an account at the first sign-in
```

The first start waits until the provider answers. For a private certificate authority, mount its certificate with
`extraVolumes` and `extraVolumeMounts` and set `SSL_CERT_DIR` in `extraEnvVars`. [git-stack](https://quench-works.com/charts/git-stack/)
brings Gitea and Keycloak connected.

## Webhooks, sign-in and mirrors inside your network

Gitea does not call private addresses, and that includes services in your own cluster. Allow them by name or by range:

```yaml
config:
  egress.allow.cluster: { DOMAINS: "**.svc.cluster.local" }
  egress.allow.office: { CIDRS: "10.20.0.0/16", PORTS: "443" }
```

A rule under `egress.scopes.webhook.allow.<name>` or `egress.scopes.migrations.allow.<name>` counts only for webhooks, or
only for migrations and mirrors.

`config` takes any [app.ini](https://docs.gitea.com/administration/config-cheat-sheet) section.
It is stored in a ConfigMap, so never put a secret in it.

## Database

### Bundled (default)

`postgresql.enabled=true` deploys the Quenchworks PostgreSQL subchart. Its password is
generated into the Secret `<release>-postgresql`, and Gitea reads it from there. The DB
connection is derived from the subchart's service automatically:

```yaml
postgresql:
  enabled: true
  auth:
    # username and database MUST differ; the bundled PG seeds the app database only
    # when it differs from both "postgres" and the superuser name.
    username: gitea
    database: giteadb
```

### External

Set `postgresql.enabled=false` and point `externalDatabase` at any reachable
PostgreSQL:

```yaml
postgresql:
  enabled: false
externalDatabase:
  host: pg.example.com
  port: 5432
  database: giteadb
  user: gitea
  password: ""            # or use existingSecret + existingSecretPasswordKey
```

## TLS

`tls.enabled=true` makes Gitea serve https on `service.port` (`PROTOCOL = https`) with a
certificate mounted at `/tls`, taken from the first source set: `tls.existingSecret` (a
`kubernetes.io/tls` Secret), a cert-manager `Certificate` (`tls.certManager.enabled` +
`issuerRef`), or else a Helm-generated CA + certificate (`tls.selfSigned.validityDays`, kept
across upgrades). Set `server.rootUrl` to the https URL users reach.

## Persistence

`persistence.enabled=true` (default) provisions a PVC for `/data` (repositories, LFS,
attachments, the host SSH key) via a `volumeClaimTemplate`. Set `persistence.enabled=false`
for an ephemeral `emptyDir` (the CI gate uses this), or bind `persistence.existingClaim`.

## Ingress

Off by default. `ingress.enabled=true` plus at least one host publishes the HTTP UI/API
through an Ingress; the backend port is resolved from the chart's own Service, so only
the host is required:

```yaml
ingress:
  enabled: true
  className: nginx
  hosts:
    - host: gitea.example.com     # a host with no `paths` gets one "/" Prefix path
  tls:
    - hosts: [gitea.example.com]
      secretName: gitea-tls
```

`ingress.annotations` passes controller annotations through, and `ingress.servicePort`
overrides the resolved port. Note this fronts HTTP only: **git over SSH is a TCP
protocol and cannot traverse an Ingress** -- expose port 22 with
`service.type=LoadBalancer` or your controller's TCP passthrough.

## Hardening

- Runs as nonroot uid 1001 with a read-only root filesystem and all capabilities
  dropped (via `quench-common` defaults). Writable mounts: `/data`, `/etc/gitea`, `/tmp`.
- `INSTALL_LOCK=true`: the web installer is disabled; the chart configures everything.
- A generated `SECRET_KEY` + `INTERNAL_TOKEN` are stored in the managed Secret and
  preserved across upgrades (lookup-persisted).
- Open registration is disabled by default (`server.disableRegistration=true`).
- A `NetworkPolicy` and `PodDisruptionBudget` are enabled by default.

Set the public URL so Gitea builds correct clone/webhook/OAuth links:

```yaml
server:
  rootUrl: https://git.example.com/
  domain: git.example.com
```

The image is pinned by digest and signed (cosign keyless). Verify it:

```bash
cosign verify ghcr.io/quenchworks/images/gitea \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each build also ships an SPDX SBOM and SLSA provenance attestation. Verify them
with `gh attestation verify oci://ghcr.io/quenchworks/images/gitea --owner quenchworks`.
