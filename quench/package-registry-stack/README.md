# Quenchworks package-registry-stack

Private package registries for your builds, one for each package manager, each on a CVE-gated image:

| Component | For | What it does |
|---|---|---|
| [Verdaccio](https://github.com/verdaccio/verdaccio) | npm | keeps your packages, and fetches and stores packages from npmjs |
| [Athens](https://github.com/gomods/athens) | Go modules | fetches modules once and keeps them |
| [pypiserver](https://github.com/pypiserver/pypiserver) | Python | keeps your packages |
| [Reposilite](https://github.com/dzikoysk/reposilite) | Maven, Gradle | keeps your artifacts |

Need only some of them? Turn the others off, for example `--set athens.enabled=false`.

## Install

```sh
helm install registry oci://ghcr.io/quenchworks/charts/package-registry-stack -n registry --create-namespace
```

The install notes print the address and the password command for each registry. From inside the cluster:

```sh
npm config set registry http://registry-verdaccio.registry:4873/
export GOPROXY=http://registry-athens.registry:3000
pip install --trusted-host registry-pypiserver.registry \
  --index-url http://registry-pypiserver.registry:8080/simple/ <package>
```

Maven refuses plain HTTP addresses outside the machine it runs on. Give Reposilite an ingress with TLS:

```yaml
reposilite:
  ingress:
    enabled: true
    hosts: [{ host: maven.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [maven.example.com], secretName: maven-tls }]
```

```xml
<!-- pom.xml; the <server> with the same id in settings.xml has the user admin and the password -->
<distributionManagement>
  <repository><id>company</id><url>https://maven.example.com/releases</url></repository>
</distributionManagement>
```

## Before you use it

- **Anyone who can reach a registry can read from it.** Only publishing needs a password. Athens has no login at all.
  Limit who gets in with `networkPolicy`, or with a login on your ingress controller.
- **pypiserver has only what you upload.** It does not send pip on to PyPI for other packages. `pypiserver.fallbackUrl`
  turns that on.
- **Private Go modules need Git access.** Athens gets modules from their Git server: see the
  [athens chart](https://github.com/quenchworks/charts/tree/main/quench/athens).
- **npm publishes with a token, not with the password.** Run `npm login --auth-type=legacy --registry <address>` once. It
  writes the token to `~/.npmrc`. A password in `_auth` is refused.
- Each registry makes its own admin password at install and keeps it across upgrades.
- Each registry has one volume and one pod. Back up the volumes: packages you published exist nowhere else.

## Values

| Value | Default | Meaning |
|---|---|---|
| `verdaccio.enabled`, `athens.enabled`, `pypiserver.enabled`, `reposilite.enabled` | `true` | run this registry |
| `<component>.persistence.size` | `20Gi` | the volume for its packages |
| `<component>.ingress.*` | off | an address outside the cluster |
| `verdaccio.*`, `athens.*`, `pypiserver.*`, `reposilite.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, the test uses the real clients. npm and Maven publish a package and install it again, pip installs an
uploaded wheel, and go downloads a module. Publishing with a wrong password is refused by npm, pypiserver and Maven.
Then every registry restarts, and all four clients fetch their packages again with empty caches.
