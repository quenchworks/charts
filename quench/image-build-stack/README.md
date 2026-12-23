# Quenchworks image-build-stack

Build container images in the cluster without a Docker socket, and keep them next door. Each part runs on a CVE-gated image:

| Component | What it does |
|---|---|
| [BuildKit](https://github.com/moby/buildkit) | builds the images, rootless and without a privileged pod |
| [Zot](https://github.com/project-zot/zot) | the registry: keeps the images and the build cache, and deletes what lost its tag |

## Install

1. Choose a password for the account `ci`. The command asks for it and prints a line that starts with `ci:`:

```sh
kubectl run hash -it --rm --restart=Never --image=ghcr.io/quenchworks/images/httpd:2.4.72 --command -- htpasswd -nB ci
```

2. Save that line as `htpasswd`. There is no default account. Then create the Secret and install:

```sh
kubectl create namespace builds
kubectl -n builds create secret generic image-build-registry --from-file=htpasswd
helm install images oci://ghcr.io/quenchworks/charts/image-build-stack -n builds
```

BuildKit needs an `Unconfined` seccomp profile, so a namespace that enforces the `baseline` or `restricted` Pod Security
Standard refuses it. [Why](https://quench-works.com/charts/buildkit/).

## Build

From a pod in the same namespace, such as a CI job, with the password in `~/.docker/config.json`:

```sh
buildctl --addr tcp://images-buildkit:1234 build \
  --frontend dockerfile.v0 --local context=. --local dockerfile=. \
  --output type=image,name=images-zot:5000/app:1,push=true \
  --export-cache type=registry,ref=images-zot:5000/app:cache,mode=max \
  --import-cache type=registry,ref=images-zot:5000/app:cache
```

The image `ghcr.io/quenchworks/images/buildkit` contains `buildctl`. The cache is in the registry, so a new BuildKit pod
does not start from zero.

## Run the images

The nodes pull images, not the pods, and they do not know the name `images-zot`. Give the registry a real name and a
certificate that the nodes trust:

```yaml
zot:
  ingress:
    enabled: true
    className: traefik
    hosts: [{ host: registry.example.com, paths: [{ path: /, pathType: Prefix }] }]
    tls: [{ hosts: [registry.example.com], secretName: registry-tls }]
```

Push to `images-zot:5000/app:1` as before and run `registry.example.com/app:1`.

## Good to know

- **Who can build can run code.** Pods in this namespace can use the build daemon, and no others. That needs a network
  plugin that enforces NetworkPolicy. For certificates as well, set `buildkit.tls.existingSecret`.
- **Everyone who reaches the registry can pull.** For a private registry, set `anonymousPolicy` to `[]` in
  `zot.config.configJson`.
- **Inside the namespace, the password travels without encryption.** BuildKit talks to the registry over plain HTTP.
- **Images without a tag are deleted after a day.** Pushing to a tag that exists takes the tag from the older image. An image
  that you run by digest needs a tag of its own.
- Tagged images stay until you delete them, so watch the volume (`zot.persistence.size`, 50Gi).
- After a change to the Secret, run `kubectl -n builds rollout restart statefulset/images-zot`.
- Install the stack once per namespace: its ConfigMap and the Secret have fixed names.

## Values

| Value | Default | Meaning |
|---|---|---|
| `zot.persistence.size` | `50Gi` | images and build cache |
| `zot.networkPolicy.allowExternal` | `true` | `false`: only pods in this namespace reach the registry |
| `zot.config.configJson` | | the whole Zot configuration: accounts, rights and cleanup |
| `buildkit.persistence.enabled` | `false` | keep BuildKit's own cache on a volume too |
| `buildkit.resources` | 2 CPUs, 4Gi | the limit for all builds together |
| `buildkit.*`, `zot.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, a pod builds a small image with the command above. A push without the password, or with a wrong one, has to
fail. A BuildKit pod with an empty disk has to reuse the cache in the registry. A pod in another namespace must not reach
the build daemon. An image that lost its tag has to be deleted and the tagged ones have to stay. The test does not use an
Ingress, and no node pulls from the registry.
