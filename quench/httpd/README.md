# Quenchworks httpd

Hardened [Apache HTTP Server](https://httpd.apache.org) on a minimal, nonroot,
read-only-rootfs, CVE-gated image pinned by digest. Built from source on Wolfi (no
upstream distro binaries), `mpm_event`. Listens on `8080` (http). Stateless: this
chart runs a `Deployment` and scales horizontally.

## Install

```bash
helm install web oci://ghcr.io/quenchworks/charts/httpd
```

Then reach it from inside the cluster:

```bash
kubectl run web-test --rm -it --image=curlimages/curl --restart=Never -- \
  curl http://web-httpd:8080/
```

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/httpd \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Each image also ships an SPDX SBOM and SLSA build provenance as attestations.
Verify them with the GitHub CLI:

```bash
gh attestation verify oci://ghcr.io/quenchworks/images/httpd \
  --owner quenchworks
```

## Custom configuration

The image ships a working default config (`ServerRoot /usr`, `DocumentRoot
/usr/share/httpd/htdocs` with an index page, logs to stdout/stderr, all writable
paths under `/tmp`), so no config is required. The shipped `httpd.conf` ends with
`IncludeOptional /etc/httpd/conf.d/*.conf`.

- Serve your own site by mounting content over the doc root
  `/usr/share/httpd/htdocs` via `extraVolumes` / `extraVolumeMounts`.

- Add config by mounting `*.conf` drop-ins into `/etc/httpd/conf.d` the same way,
  e.g. a ConfigMap of virtual-host or reverse-proxy directives:

  ```yaml
  extraVolumes:
    - name: httpd-confd
      configMap:
        name: my-httpd-confd
  extraVolumeMounts:
    - name: httpd-confd
      mountPath: /etc/httpd/conf.d
      readOnly: true
  ```

`/etc/httpd` is read-only in the image; to replace `httpd.conf` wholesale, mount
over it with `extraVolumeMounts`.

## Values

| Key                           | Default                            | Notes                                                                                     |
| ----------------------------- | ---------------------------------- | ----------------------------------------------------------------------------------------- |
| `image.repository`            | `ghcr.io/quenchworks/images/httpd` |                                                                                           |
| `image.digest`                | (CI-written)                       | Required. Charts pin by digest, never a tag.                                              |
| `replicaCount`                | `1`                                | Stateless; scale freely (ignored when autoscaling is on).                                 |
| `service.port`                | `8080`                             | http (named `http`).                                                                      |
| `service.httpsPort` | `443` | HTTPS (pod 8443), only with `tls.enabled`. |
| `tls.enabled` | `false` | A mod_ssl virtual host on 8443 over the default doc root (cert at `/tls`, config in `/etc/httpd/conf.d`). |
| `tls.existingSecret` | `""` | Use this `kubernetes.io/tls` Secret (1st choice). |
| `tls.certManager.enabled` | `false` | Request a cert-manager `Certificate` from `tls.certManager.issuerRef` (2nd choice). |
| `tls.selfSigned.validityDays` | `365` | Otherwise Helm generates a CA + certificate, kept across upgrades. |
| `autoscaling.enabled`         | `false`                            | Optional CPU HPA (`minReplicas`/`maxReplicas`).                                           |
| `networkPolicy.enabled`       | `true`                             | Ingress to port 8080.                                                                     |
| `networkPolicy.allowExternal` | `true`                             | A web server usually wants external ingress; set `false` to restrict to the namespace.    |
| `podDisruptionBudget.enabled` | `true`                             | `maxUnavailable: 1`.                                                                        |
| `ingress.enabled`             | `false`                            | Create an Ingress for this chart. HTTP only.                                              |
| `ingress.className`           | `""`                               | IngressClass to claim it. Empty leaves it unset, so the cluster default applies.          |
| `ingress.annotations`         | `{}`                               | Controller annotations (rewrite targets, body size, cert-manager issuer, ...).            |
| `ingress.servicePort`         | `null`                             | Backend port. Unset resolves `service.port`, then `service.ports.http` / `.https`.        |
| `ingress.hosts`               | `[]`                               | e.g. `[{host: app.example.com}]`. A host with no `paths` gets a single `/` `Prefix` path. |
| `ingress.tls`                 | `[]`                               | Standard Ingress TLS list, e.g. `[{hosts: [app.example.com], secretName: app-tls}]`.      |

Plus the shared `quench-common` knobs (scheduling, probes, sidecars, extra
env/volumes, security contexts). Liveness/readiness/startup default to `tcpSocket`
checks on `8080`.

## Security

Runs nonroot (uid 1001) on a read-only root filesystem with all capabilities
dropped and privilege escalation disabled. A writable `emptyDir` is mounted at
`/tmp` for httpd's pid, runtime dir and mutex (the only writable paths the default
config needs). Logs go to stdout/stderr. The NetworkPolicy is the trust boundary.

## Notes

Depends on the `quench-common` library chart, pulled from
`oci://ghcr.io/quenchworks/charts/quench-common`. No TLS server is configured by
default; TLS is left to the operator (mount certs and a `conf.d` drop-in, or front
with an ingress controller / gateway).
