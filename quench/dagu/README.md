# Quenchworks Dagu

Hardened [Dagu](https://dagu.sh): a workflow engine with a web UI that needs no database. A workflow is a YAML file with steps, a
schedule, retries and conditions; Dagu runs it and keeps the history and the logs. The image is built from source and runs as uid
1001 on a read-only root. It is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install dagu oci://ghcr.io/quenchworks/charts/dagu -n dagu --create-namespace
kubectl get secret -n dagu dagu-dagu -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward -n dagu svc/dagu-dagu 8080:8080
```

Open `http://localhost:8080` and sign in as `admin` with that password. In Dagu itself the first visitor becomes the admin; this chart
makes the admin before the server takes its first request.

## Workflows

Write them in the UI, or keep them in your values:

```yaml
timezone: Europe/Madrid
workflows:
  morning: |
    schedule: "0 7 * * *"
    steps:
      - name: fetch
        command: curl -fsS -o /tmp/rates.json https://example.com/rates.json
      - name: check
        command: jq -e .date /tmp/rates.json
        depends: fetch
```

A workflow from the values replaces the one with the same name at each start. One that you take out of the values stays on the volume
until you delete it in the UI.

**The steps run in this pod,** with `bash`, `curl`, `git`, `jq` and `ssh`. For other tools, build an image on top of this one. Only
`/var/lib/dagu` and `/tmp` are writable. Steps that start containers need a Docker socket, which this chart does not give them.

**Whoever can edit workflows can run commands here,** and read everything on the volume and in the environment of the pod. Give that role
only to people you trust with it.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `admin.username`, `admin.password` | `admin`, generated | The first admin, made when there are no users |
| `workflows` | `{}` | Workflows as name and YAML text |
| `timezone` | `Etc/UTC` | The time zone of the schedules |
| `drainSeconds` | `0` | How long a stopping pod waits for running workflows, for example during an upgrade |
| `publicURL` | `""` | The address people open, for links in messages |
| `settings` | `{}` | More environment variables (`DAGU_*`) |
| `extraEnvVarsSecret` | `""` | A Secret with variables that the steps can use too |
| `resources` | up to 2 CPU, 1Gi | For Dagu and the steps together |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | `/var/lib/dagu`: workflows, history, logs, accounts |

The chart runs one pod. Dagu can also spread work over several machines; this chart does not set that up. Sign-in with your own provider
is part of Dagu's paid license.

Dagu's step for reading PDF files brings a copy of PDFium that vulnerability scanners cannot see inside the program. Do not feed it files
from strangers.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/dagu \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
