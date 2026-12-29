# Quenchworks smtp4dev

Hardened [smtp4dev](https://github.com/rnwood/smtp4dev): a fake SMTP server for development and testing. It
accepts every message sent to it, keeps it instead of delivering it, and shows it in a web UI with an API, IMAP and
POP3 to read the mail back (it can also relay chosen messages to a real server). The image builds it from the release
tag: the Vue client with vite and the server with dotnet publish (self-contained, on Microsoft's official .NET SDK),
with the vulnerable MailKit, AngleSharp and browser libraries it bundles moved to fixed versions. It runs as uid 1001
on a read-only root filesystem, and is CVE-gated at build, cosign-signed and pinned by digest.

## Install

```bash
helm install smtp4dev oci://ghcr.io/quenchworks/charts/smtp4dev -n smtp4dev --create-namespace
```

Point your applications at `smtp4dev.smtp4dev:25` (no TLS, no auth), then open the web UI on port 8080.

There is no sign-in by default: anyone who reaches the web UI, IMAP or POP3 can read every captured message. Keep
the Service internal, or ask for a password. **You need both settings:** the first protects the web UI and the API, the
second SMTP, IMAP and POP3, so your applications then have to sign in too.

```yaml
settings:
  ServerOptions__WebAuthenticationRequired: "true"
  ServerOptions__AuthenticationRequired: "true"
extraEnvVarsSecret: smtp4dev-users   # keys ServerOptions__Users__0__Username and ServerOptions__Users__0__Password
```

## Behind a proxy

smtp4dev 3.22 refuses changes that come from other websites, so it has to know its own address. If your proxy changes the `Host`
header, name the address you open in the browser. Without it, live updates may be slower, and over plain HTTP deleting mail is refused:

```yaml
settings:
  ServerOptions__PublicOrigin: https://mail-test.example.com
```

## Configuration

| Value | Default | Notes |
|---|---|---|
| `service.ports.http` | `8080` | Web UI and API (container port 8080) |
| `service.ports.smtp` | `25` | SMTP (container port 2525) |
| `service.ports.imap` | `143` | IMAP (container port 1143) |
| `service.ports.pop3` | `110` | POP3 (container port 1110) |
| `settings` | `{}` | smtp4dev settings as environment variables (`ServerOptions__HostName`, `RelayOptions__SmtpServer`) |
| `persistence.size` | `1Gi` | `/smtp4dev`: the SQLite database with the captured mail |

smtp4dev runs one replica: its database is on a ReadWriteOnce volume.

## Verify the image

```bash
cosign verify ghcr.io/quenchworks/images/smtp4dev \
  --certificate-identity-regexp 'https://github.com/quenchworks/.+' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
