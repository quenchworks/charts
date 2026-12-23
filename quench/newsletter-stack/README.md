# Quenchworks newsletter-stack

Newsletters from your own server. Set your domain, and the lists and the mail server are connected, each part on a
CVE-gated image:

| Component | What it does |
|---|---|
| [listmonk](https://github.com/knadh/listmonk) | lists, subscribers and campaigns |
| [Stalwart](https://github.com/stalwartlabs/stalwart) | the mail server that sends them, and the mailbox for the replies |
| PostgreSQL | listmonk's database |

## Install

```sh
helm install news oci://ghcr.io/quenchworks/charts/newsletter-stack -n news --create-namespace \
  --set mail.domain=example.com \
  --set mail.rootURL=https://news.example.com \
  --set stalwart.hostname=mail.example.com
```

A Job then makes the mailbox `newsletter@example.com` on Stalwart and tells listmonk to send through it. The install
notes print the command to see that it finished, and the ones to open each app and to read its password.

The Job runs again on every upgrade and changes only what is missing. A mail server that you set in listmonk yourself
stays as it is.

## Before you send to other people

The test for this chart sends mail inside the cluster. Whether other mail servers accept yours depends on these steps,
which no chart can do for you:

1. **DNS.** In Stalwart, open your domain and publish the records it shows: MX, SPF, DKIM and DMARC. Stalwart makes the
   DKIM keys itself.
2. **Port 25 out.** Many cloud providers block it. Without it, no mail leaves the cluster. Ask your provider, or enter
   their mail relay in Stalwart.
3. **Reverse DNS.** The address your mail comes from should resolve to `stalwart.hostname`.
4. **Mail in.** For replies and bounces, set `stalwart.service.type=LoadBalancer` and point the MX record at it.
5. **A real certificate.** Stalwart starts with one it made itself. Set up a real one before people connect to it.
6. **listmonk's address.** Set `mail.rootURL` and `listmonk.ingress`. Every mail has a link to unsubscribe, and it
   starts with that address.

Then start small. A new mail server that sends a lot on its first day is often treated as spam.

## Good to know

- listmonk talks to Stalwart over TLS but does not check its certificate, because Stalwart's first one is self-made. The
  connection stays inside the cluster.
- Stalwart's `admin` login is meant for the first setup. After you make your own administrator, set
  `stalwart.auth.enabled=false`. The Job then no longer runs, and the mailbox keeps its password.
- To use another mail service, set `stalwart.enabled=false` and enter that service in listmonk under Settings, SMTP.
- `mail.*` is read while the mail server in listmonk is still its example. Later changes belong in listmonk itself.
- Back up PostgreSQL (lists and campaigns) and Stalwart's volume (mail and settings).

## Values

| Value | Default | Meaning |
|---|---|---|
| `mail.domain` | `""` | your domain; empty leaves the two apps unconnected |
| `mail.mailbox` | `newsletter` | the part before the @ |
| `mail.name` | `Newsletter` | the sender's name that readers see |
| `mail.rootURL` | `""` | listmonk's address in the browser |
| `mail.existingSecret` | `""` | a Secret with the mailbox password under `password` |
| `stalwart.enabled` | `true` | the mail server |
| `stalwart.hostname` | `""` | the name it gives to other mail servers |
| `stalwart.persistence.size` | `10Gi` | the volume for mail and settings |
| `listmonk.postgresql.primary.persistence.size` | `8Gi` | the volume for the database |
| `listmonk.*`, `stalwart.*` | | every value of that component's own chart |

## Release gate

On a kind cluster, a campaign made in listmonk has to arrive in a mailbox on Stalwart, with a DKIM signature, the right
sender and a working address in its unsubscribe link. Stalwart has to refuse to relay for a stranger, to send without a
login, and to let the newsletter mailbox send as somebody else. Then all pods restart and the chart is upgraded: the first
mail is still there, a second campaign arrives, and a mail server setting changed by hand is unchanged.
