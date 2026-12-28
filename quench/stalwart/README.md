# Quenchworks stalwart

[Stalwart](https://stalw.art) 1.4: a mail and collaboration server in one Rust binary. SMTP with spam
filtering, DKIM, SPF, DMARC and ARC, IMAP, POP3, JMAP, ManageSieve, CalDAV, CardDAV and WebDAV, with a web
admin UI. The image builds Stalwart from source on Wolfi without the enterprise feature, so it is AGPL-3.0
only, with the web UI and spam rules baked in at pinned versions. CVE-gated, cosign-signed and pinned by
digest.

```sh
helm install mail oci://ghcr.io/quenchworks/charts/stalwart \
  --set hostname=mail.example.com --set service.type=LoadBalancer
kubectl get secret mail-stalwart -o jsonpath='{.data.password}' | base64 -d
kubectl port-forward svc/mail-stalwart 8080:8080   # http://127.0.0.1:8080/admin/, user admin
```

Point your MX record at the LoadBalancer address. Log in to the web UI as `admin` with the generated
password, create your domain, accounts and your own administrator, then upgrade with `auth.enabled=false`.

What differs from upstream's container:

- Nonroot (uid 1001) on a read-only root filesystem, no capabilities. The pod sets the namespaced sysctl
  `net.ipv4.ip_unprivileged_port_start=0` so Stalwart can bind 25, 465, 993, 995 and 443 as uid 1001; the
  kubelet allows it by default (Kubernetes 1.22 or newer).
- `/etc/stalwart/config.json` comes from a ConfigMap and only names the datastore (`datastore`, RocksDB on
  the volume by default). Every other setting lives in the datastore and is changed in the web UI.
- `admin` is Stalwart's recovery administrator (`STALWART_RECOVERY_ADMIN`): full access and no two-factor
  authentication. Turn it off once you have your own administrator.
- The self-signed certificate on 443, 465, 993 and 995 is regenerated on every start. Configure ACME or your
  own certificate in the web UI before serving clients.
- One replica with the `Recreate` strategy: RocksDB holds an exclusive lock on its volume. For several
  replicas, point `datastore` at PostgreSQL or another shared store.

## Values

| Key | Default | Notes |
|---|---|---|
| `hostname` | pod hostname | The SMTP greeting and generated URLs |
| `service.type` | `ClusterIP` | `LoadBalancer` to take mail from the internet |
| `service.ports` | 25, 465, 993, 995, 4190, 443, 8080 | Every listener Stalwart creates on first start |
| `datastore` | RocksDB on the volume | Written to `config.json` |
| `auth.enabled` / `auth.password` / `auth.existingSecret` | on / generated | The recovery administrator |
| `persistence.size` | `10Gi` | `/var/lib/stalwart`: settings, accounts, mail, search index, queues |
| `ingress.*` | off | The web UI, JMAP and DAV over the HTTP listener, with TLS |

## Upgrading to Stalwart 1.4

**Your data stays, but people cannot use the new calendar links yet.** The roles of an existing server lack the permissions
for them. Add them once, then take the variable out again:

```sh
helm upgrade mail oci://ghcr.io/quenchworks/charts/stalwart --reset-then-reuse-values \
  --set 'extraEnvVars[0].name=STALWART_UPDATE_ROLE_PERMISSIONS' --set-string 'extraEnvVars[0].value=true' --wait
helm upgrade mail oci://ghcr.io/quenchworks/charts/stalwart --reset-then-reuse-values --set 'extraEnvVars=null'
```

If you already use `extraEnvVars`, add the variable to your list instead. A new install needs none of this.

**Alerts on failed sign-ins may need a new limit.** A first request without a password now counts as
`auth.credentials-required` and no longer as `auth.failed`.

## Release gate

Every release installs the chart on kind, checks that SMTP greets with the configured hostname on 25 and IMAPS
answers on 993, logs in to JMAP as the recovery administrator (a wrong password gets 401), creates a mailbox,
and checks that it survives a pod replacement.
