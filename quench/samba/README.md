# Quenchworks samba

[Samba](https://www.samba.org/) 4.25.3's `smbd` as a standalone SMB file server for Linux, macOS
and Windows clients, or for [csi-driver-smb](../csi-driver-smb). The image comes from Wolfi's
samba-server packages plus a QuenchWorks `smb.conf`, CVE-gated, cosign-signed and pinned by digest.

```sh
helm install files oci://ghcr.io/quenchworks/charts/samba -n files --create-namespace
kubectl -n files get secret files-samba -o jsonpath='{.data.password}' | base64 -d
```

Clients connect to `//files-samba.files.svc.cluster.local/share` as user `smb` with that password.
The share lives on the PersistentVolume at `/share`; files land owned by uid 1001. The server speaks
SMB2.1 and up on port 445 only, with no NetBIOS, printing or guest access.

`smbd` runs as root, because it switches to each signed-in user's uid, but with every capability
dropped except `CHOWN`, `SETUID`, `SETGID` and `NET_BIND_SERVICE`, no privilege escalation and a
read-only root filesystem. Samba's own state is rebuilt on every start: the entrypoint sets the
password from the Secret each time.

## Values

| Key | Default | Notes |
|---|---|---|
| `auth.existingSecret` | `""` | Secret with a `password` key; empty generates one, kept across upgrades |
| `config` | `""` | A complete `smb.conf` in place of the default; shares must live under `/share` |
| `persistence.enabled` / `.size` / `.storageClass` | `true` / `8Gi` / `""` | The share's volume |
| `service.type` / `.port` | `ClusterIP` / `445` | |
| `image.tag` | | Run your own image: set `image.tag` and `image.digest=""` |

## Release gate

Every release installs the chart on kind with a generated password. A client pod signs in as `smb`,
creates a directory and lists it, the directory is checked on the server as owned by uid 1001, and
a wrong password is refused.
