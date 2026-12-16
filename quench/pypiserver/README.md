# Quenchworks pypiserver

Hardened [pypiserver](https://github.com/pypiserver/pypiserver), a minimal PyPI-compatible index for private Python
packages: upload with twine, install with `pip --index-url`. CVE-gated, cosign-signed and pinned by digest. The image
installs pinned wheels by hash into a Python 3.13 venv and runs with no shell as uid 1001 on a read-only root
filesystem. pip is left out of the image, so the `pypi-server update` subcommand is not available.

## Install

```bash
helm install pypi oci://ghcr.io/quenchworks/charts/pypiserver
kubectl port-forward svc/pypi-pypiserver 8080
kubectl get secret pypi-pypiserver -o jsonpath='{.data.admin-password}' | base64 -d
twine upload --repository-url http://localhost:8080/ -u admin dist/*
pip install --index-url http://localhost:8080/simple/ mypackage
```

## Users

Uploaders come from an htpasswd file in a Secret, mounted read-only. The chart writes one admin user (bcrypt); its
password is generated, and kept across upgrades, when `auth.admin.password` is empty. To manage users yourself, put a
whole htpasswd file (bcrypt, md5 or sha1 entries) in a Secret and set `auth.existingSecret`.

## Configuration

| Key | Default | Description |
|---|---|---|
| `auth.actions` | `[update]` | Actions that need a login: `update`, `download`, `list` |
| `auth.admin.username` | `admin` | The uploader the chart writes |
| `auth.admin.password` | `""` | Its password; generated and kept when empty |
| `auth.existingSecret` | `""` | A Secret holding your own htpasswd file (key `auth.existingSecretKey`) |
| `overwrite` | `false` | Let an upload replace an existing file |
| `fallbackUrl` | `""` | Redirect for packages this index does not have; empty turns the redirect off |
| `extraArgs` | `[]` | More `pypi-server run` arguments |
| `persistence.size` | `20Gi` | Package volume size |
| `service.port` | `8080` | HTTP Service port |

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/pypiserver \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
