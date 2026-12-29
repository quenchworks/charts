# Quenchworks Apache Answer

Hardened [Apache Answer](https://answer.apache.org), a question and answer site for your team, product or community: votes, accepted
answers, tags, reputation, badges and search. The image is one Go binary built from source with its web app embedded. It runs as uid
1001 on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by digest. PostgreSQL comes with the chart.

## Install

Name your address, because Answer saves it with every uploaded picture and uses it in e-mails:

```bash
helm install qa oci://ghcr.io/quenchworks/charts/answer \
  --set site.name="Our questions" --set site.url=https://qa.example.com \
  --set admin.email=you@example.com --set site.contactEmail=you@example.com
kubectl get secret qa-answer -o jsonpath='{.data.admin-password}' | base64 -d
```

To try it on your machine, leave `site.url` as it is, run `kubectl port-forward svc/qa-answer 8080` and open `http://localhost:8080`.
Sign in with `admin.email` and the password above.

`site.*` and `admin.*` are written into an empty database once. After that, change them in the admin panel. Sign-up is open at first:
the admin panel can close it, limit it to e-mail domains, or show the whole site only to people who sign in. Set your mail server
there too, because Answer confirms new addresses by e-mail.

A forgotten admin password can be set again in the Pod. The command asks for the new one:

```bash
kubectl exec -it deploy/qa-answer -- answer passwd -e you@example.com
```

## No open installer

Answer has a web installer that makes its first visitor the admin. Upstream opens it also when an unattended install fails, and when
the database does not answer at the start. In this image both end with an error and Kubernetes tries again. The chart installs
unattended, so nobody ever sees the installer.

## Uninstall

`helm uninstall` leaves the database, the uploads and the generated passwords, so a new install under the same name goes on where you
stopped. To delete everything:

```bash
helm uninstall qa
kubectl delete pvc,secret -l app.kubernetes.io/instance=qa
```

## Visitors' addresses

Answer asks for a captcha when one address does too much. It takes the address from `X-Forwarded-For`, whoever wrote it. Make sure
that your proxy overwrites the header (ingress-nginx does, unless `use-forwarded-headers` is on), and that visitors cannot go around it:

```yaml
networkPolicy:
  allowExternal: false
  from:
    - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: ingress-nginx } }
```

## How it starts

Three init containers run before the server. `prepare` writes the config file with the database password and waits for the database,
`install` makes the tables, the site and the first admin in an empty database, and `upgrade` applies the migrations of a newer release.
Back up the database and the volume before you upgrade.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `site.url` | `http://localhost:8080` | The address people open |
| `site.name`, `site.language`, `site.contactEmail` | `Apache Answer`, `en_US`, `admin@example.com` | The site at the first start |
| `admin.name`, `admin.email` | `admin`, `admin@example.com` | The first admin |
| `admin.password` | generated | 8 to 32 characters, or `admin.existingSecret` |
| `swagger.enabled` | `false` | API documentation at `/swagger/index.html` |
| `postgresql.enabled` | `true` | Bundled PostgreSQL; `false` and `externalDatabase.*` for your own |
| `persistence.size` | `5Gi` | Uploads and sessions |
| `ingress.enabled` | `false` | Ingress to the HTTP port |
| `networkPolicy.allowExternal`, `networkPolicy.from` | `true`, `[]` | Who may reach the HTTP port |

If you render the chart without access to the cluster (`helm template`, Argo CD), set `admin.existingSecret`: the chart cannot look up
the password it made before, and would make another.

## Changes to upstream

- `answer init` and `answer upgrade` end with an error when they fail, as described above.
- The web app uses current releases of i18next, axios, React Router, lodash and other libraries, because the ones in the release have
  open advisories. Answer's own tests pass with them.
- Profile pictures are resized with `disintegration/imaging` 1.6.2, which has no fixed release for CVE-2023-36308. We patch it at build
  time, and the boot test uploads the crafted picture. See the [VEX statement](https://quench-works.com/vex/answer/).
- Answer compiles plugins into its binary. This image has the ones of the upstream release and no others.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/answer \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
