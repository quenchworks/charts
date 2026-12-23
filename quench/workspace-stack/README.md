# Quenchworks workspace-stack

Files and tasks for a team, with one account per person. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [ownCloud Infinite Scale](https://github.com/owncloud/ocis) (oCIS) | files, sharing, desktop and mobile sync, and the accounts |
| [Vikunja](https://github.com/go-vikunja/vikunja) | tasks and projects as lists, boards and timelines |

People sign in to Vikunja with their oCIS account. You manage users only in oCIS. Neither part needs a database server.

## Install

You need two names in DNS, an ingress controller, and certificates that browsers trust:

```yaml
# workspace.yaml
tasksUrl: https://tasks.example.com
ocis:
  ocisUrl: https://files.example.com
  ingress:
    enabled: true
    hosts: [{ host: files.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [files.example.com], secretName: files-tls }]
vikunja:
  ingress:
    enabled: true
    hosts: [{ host: tasks.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [tasks.example.com], secretName: tasks-tls }]
```

```sh
helm install work oci://ghcr.io/quenchworks/charts/workspace-stack -n workspace --create-namespace -f workspace.yaml
```

Sign in to oCIS as `admin`, with the password from the command in the install notes, and add your people under *Admin
Settings, Users*. Give each one an email address: Vikunja needs it.

Many ingress controllers limit the size of an upload. For NGINX, raise it with the annotation
`nginx.ingress.kubernetes.io/proxy-body-size: "0"` in `ocis.ingress.annotations`.

## If Vikunja shows no sign-in button

Vikunja asks oCIS for its sign-in settings at `ocis.ocisUrl`, the public address, from inside the cluster. Check that a
pod can reach that address. If your certificate comes from a private CA, Vikunja has to trust it:

```yaml
vikunja:
  extraEnvVars: [{ name: SSL_CERT_FILE, value: /ca/ca.crt }]
  extraVolumes: [{ name: ca, configMap: { name: my-ca } }]
  extraVolumeMounts: [{ name: ca, mountPath: /ca, readOnly: true }]
```

## Good to know

- Sign-up and password login in Vikunja are off. Apps that cannot open a browser for the sign-in use an API token from
  Vikunja's settings.
- Removing a person in oCIS stops new sign-ins. It does not delete their tasks, and an open Vikunja session lasts until
  it runs out.
- After you change `tasksUrl` or `ocis.ocisUrl`, restart both:
  `kubectl rollout restart deployment/<release>-ocis statefulset/<release>-vikunja`.
- Install the stack once per namespace: the two Secrets it makes have fixed names.
- Back up both volumes: `<release>-ocis` has the files and the accounts, and Vikunja's has the tasks and attachments.

## Values

| Value | Default | Meaning |
|---|---|---|
| `tasksUrl` | `https://tasks.example.com` | Vikunja's address |
| `ocis.ocisUrl` | `https://files.example.com` | oCIS's address |
| `ocis.persistence.size` | `10Gi` | the volume for files |
| `vikunja.persistence.size` | `1Gi` | the volume for tasks and attachments |
| `ocis.*`, `vikunja.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, with a certificate from a private CA, the test makes a user in oCIS. That user stores a file, signs in
to Vikunja through oCIS's login form and writes a task. A wrong password, a made-up sign-in code, a sign-up and a password
login in Vikunja all have to fail. After an upgrade and new pods, the file, the task and the sign-in still have to work.
The test talks to the services directly: it does not cover an ingress controller, a browser or the mobile apps.
