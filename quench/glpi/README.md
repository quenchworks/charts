# Quenchworks GLPI

Hardened [GLPI](https://glpi-project.org): an inventory of computers, software, licenses and contracts, with a help desk for tickets. The
image is built from source and runs on Wolfi with PHP 8.4 and QuenchWorks' nginx, as uid 1001. It is CVE-gated at build, cosign-signed and
pinned by digest. MariaDB comes with the chart.

## Install

```bash
helm install help oci://ghcr.io/quenchworks/charts/glpi -n help --create-namespace \
  --set siteUrl=https://help.example.com --set 'trustedProxies={10.244.0.0/16}'
kubectl get secret -n help help-glpi -o jsonpath='{.data.admin-password}' | base64 -d
```

Put your Ingress in front of the Service `help-glpi` on port 8080, and sign in as `glpi` with that password. `trustedProxies` is the network
of your ingress controller, often the pod network of the cluster.

**There is no web installer, and no public password.** GLPI ships with four accounts whose passwords are in its documentation. Here `glpi`
gets the password from the Secret, and `tech`, `normal` and `post-only` are turned off with random ones.

## Configuration

| Key | Default | What it does |
|---|---|---|
| `siteUrl` | `""` | The address people open; it is in mails, and written at every start |
| `trustedProxies` | `[]` | Proxies that may say who the visitor is (`X-Forwarded-For`) and that they came over https (`X-Forwarded-Proto`) |
| `admin.password` | generated | The first password of `glpi` |
| `language` | `en_GB` | Language of the installation |
| `mariadb.enabled` | `true` | The bundled MariaDB |
| `externalDatabase.*` | | Your own MariaDB or MySQL, with `mariadb.enabled=false` |
| `settings` | `{}` | More of GLPI's constants as environment variables |
| `tls.enabled` | `false` | HTTPS on 8080 (existing Secret, cert-manager or a Helm-made CA) |
| `persistence.size` | `5Gi` | Documents, the configuration with its key, and plugins |

GLPI does not work with PostgreSQL. In `settings`, use only constants that are a text or a number: GLPI reads the environment as text.

## Good to know

- **Scheduled jobs** (mails, notifications, imports, cleanup) run in the same pod. You need no cron job.
- **The inventory agent** sends to `/front/inventory.php`. It is off in GLPI until you turn it on in the UI, under Administration, Inventory.
- **Plugins** from the marketplace go to the volume.
- **Upgrades** come with a new image, which migrates the database at its start.

## Backups

Back up the database and the volume together. The volume has the key that decrypts passwords in the database, such as those of mail servers
and LDAP. An uninstall keeps the volumes and the Secret `<fullname>`.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/glpi \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
