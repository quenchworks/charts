# SonarQube

[SonarQube Community Build](https://github.com/SonarSource/sonarqube) (LGPL-3.0): continuous code-quality and
security inspection. One pod runs the web UI and API, the Compute Engine and the embedded Elasticsearch, on a
bundled PostgreSQL. The image is the QuenchWorks build: nonroot, CVE-gated, cosign-signed and pinned by digest.

```bash
helm install sonarqube oci://ghcr.io/quenchworks/charts/sonarqube
kubectl port-forward svc/sonarqube 9000
```

## First login

User `admin`. SonarQube starts with admin/admin; a post-install Job replaces it with the password in the
`<release>-sonarqube-admin` Secret (`adminPassword`, or generated once and kept across upgrades):

```bash
kubectl get secret sonarqube-admin -o jsonpath='{.data.password}' | base64 -d
```

## Scanners need their own Java

SonarQube normally hands scanners a JRE to download. This image does not carry those JRE archives (the CVE scan
cannot read inside them), so run scanners with `sonar.scanner.skipJreProvisioning=true` on a machine with Java 17+,
or use a scanner build that embeds its JRE.

## Production

- **vm.max_map_count.** The embedded Elasticsearch wants `vm.max_map_count >= 524288`. Its bootstrap checks are
  off by default because a container cannot raise it. Raise it on the nodes, or set `initSysctl.enabled: true`
  (a privileged init container), then set `esBootstrapChecks: true`.
- **Database.** The bundled PostgreSQL is fine for one instance. For an external one set
  `postgresql.enabled: false` and `externalDatabase.url`, `.username`, `.existingSecret`.
- **Persistence.** `persistence` holds the Elasticsearch indexes. SonarQube rebuilds them from PostgreSQL if they
  are lost, which takes time on a large instance.

## What the image changes

The official distribution carries 66 vulnerable library copies, fixed in the image by replacing or overlaying the
jars. One is VEXed rather than fixed: ognl 3.4.4, relocated inside MyBatis 3.5.19 (the newest MyBatis), which
evaluates OGNL only from the mapper XML compiled into the jar. The Elasticsearch SQL CLI and the scanner JREs are
not shipped.

## Values

| Key | Default | Meaning |
|---|---|---|
| `adminPassword` | `""` | Admin password (12+ of letters, digits, `- _ . ~`); generated when empty |
| `esBootstrapChecks` | `false` | Run Elasticsearch's bootstrap checks |
| `initSysctl.enabled` | `false` | Privileged init container that sets `vm.max_map_count` |
| `persistence.enabled` / `.size` | `true` / `10Gi` | PVC for `/opt/sonarqube/data` |
| `postgresql.enabled` | `true` | Bundled PostgreSQL |
| `externalDatabase.*` | | External PostgreSQL when the bundled one is off |
| `extraEnv` | `[]` | Extra `SONAR_*` environment variables |
| `resources` | 3Gi / 6Gi memory | Container resources |
| `ingress.*` | off | Ingress for the web UI |
