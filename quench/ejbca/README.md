# EJBCA

[EJBCA Community Edition](https://www.ejbca.org), Keyfactor's open-source PKI: certificate authorities, registration,
CRLs and OCSP, with SCEP, CMP, web services and REST endpoints. It runs on WildFly with its database in the bundled
PostgreSQL. The image is built from source by QuenchWorks, CVE-gated, signed with cosign and pinned by digest.

## Install

```sh
helm install ejbca oci://ghcr.io/quenchworks/charts/ejbca
```

The first start creates the database tables and takes a few minutes. The startup probe waits up to 10 minutes.

## Administer

Run the EJB CLI inside the pod. It reaches the server over loopback (port 4447), which is not exposed outside the pod.

```sh
kubectl exec deploy/ejbca-ejbca -- ejbca ca init --caname MyCA --dn "CN=MyCA" --tokenType soft --tokenPass null \
  --keytype RSA --keyspec 3072 -v 3650 --policy null -s SHA256WithRSA
kubectl exec deploy/ejbca-ejbca -- ejbca ca listcas
```

## Admin and RA web (client-certificate TLS)

The admin web (`/ejbca/adminweb`) and the RA web (`/ejbca/ra`) authenticate administrators by TLS client
certificate on port 8443. Issue a management CA, a server keystore and a superadmin certificate with the CLI, then
hand the keystores to the chart:

```sh
E="kubectl exec deploy/ejbca-ejbca --"
$E ejbca ca init --caname ManagementCA --dn "CN=ManagementCA" --tokenType soft --tokenPass null \
  --keytype RSA --keyspec 3072 -v 3650 --policy null -s SHA256WithRSA
$E ejbca ra addendentity --username tlsserver --dn "CN=ejbca.example.com" --altname "dNSName=ejbca.example.com" \
  --caname ManagementCA --type 1 --token P12 --password "$TLS_PASS" --certprofile SERVER
$E ejbca ra setclearpwd tlsserver "$TLS_PASS"
$E ejbca ra addendentity --username superadmin --dn "CN=SuperAdmin" --caname ManagementCA --type 1 --token P12 \
  --password "$ADMIN_PASS"
$E ejbca ra setclearpwd superadmin "$ADMIN_PASS"
$E ejbca batch tlsserver -dir /tmp/tls
$E ejbca batch superadmin -dir /tmp/tls
$E ejbca roles addrolemember --role "Super Administrator Role" --caname ManagementCA --with WITH_COMMONNAME --value SuperAdmin
$E ejbca ca getcacert --caname ManagementCA -f /tmp/tls/ca.pem
$E keytool -importcert -noprompt -alias managementca -file /tmp/tls/ca.pem -keystore /tmp/tls/truststore.p12 \
  -storetype PKCS12 -storepass "$TLS_PASS"
for f in tlsserver truststore superadmin; do $E base64 /tmp/tls/$f.p12 | base64 -d > $f.p12; done
kubectl create secret generic ejbca-tls --from-file=keystore.p12=tlsserver.p12 \
  --from-file=truststore.p12=truststore.p12 --from-literal=password="$TLS_PASS"
helm upgrade ejbca oci://ghcr.io/quenchworks/charts/ejbca --reset-then-reuse-values --set tls.existingSecret=ejbca-tls
```

Import `superadmin.p12` into your browser and open `https://<host>:8443/ejbca/adminweb/`. The keystore and the
truststore share the one password. `/tmp` in the pod is an emptyDir: delete `/tmp/tls` once the files are out. An
Ingress in front of 8443 must pass TLS through (or forward the client certificate), or the admin web sees no
certificate.

## Values

| Key | Default | Meaning |
|---|---|---|
| `postgresql.enabled` | `true` | Bundled PostgreSQL. Set `false` and fill `externalDatabase` to use your own. |
| `externalDatabase.host`, `.port`, `.database`, `.username` | `""`, `5432`, `ejbca`, `ejbca` | External PostgreSQL. |
| `externalDatabase.existingSecret` | `""` | Secret holding the password (key `externalDatabase.existingSecretPasswordKey`). |
| `javaOpts` | `""` | Extra JVM options for WildFly. |
| `resources` | 1Gi request, 3Gi limit | The JVM needs about 1.5Gi at steady state. |
| `ingress.*` | off | Ingress for the public endpoints. Terminate TLS there. |
| `tls.existingSecret`, `tls.passwordKey` | `""`, `password` | Secret with `keystore.p12`, `truststore.p12` and their password: client-certificate TLS on 8443. |
| `networkPolicy.enabled` | `true` | Allows 8080 (and 8443 with `tls`) in, DNS and PostgreSQL out. |

Port 8080 is plain HTTP: put TLS in front with an Ingress before exposing the public endpoints.
