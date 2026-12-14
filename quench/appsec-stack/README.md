# Quenchworks appsec-stack

Application security in one install: [DefectDojo](https://www.defectdojo.org/) as the place findings
land and get tracked, [Dependency-Track](https://dependencytrack.org/) analysing the SBOMs you
upload, and [ZAP](https://www.zaproxy.org/) as a scanner driven over its API. All images are
QuenchWorks builds: CVE-gated, pinned by digest and cosign-signed.

| Component | Chart | Name in the cluster |
|---|---|---|
| DefectDojo 3.5.400 | defectdojo 1.1.2026121400 | `<release>-defectdojo` (web, celery worker, celery beat), PostgreSQL `<release>-postgresql`, Valkey `<release>-valkey` |
| Dependency-Track 5.1.2 | dependency-track 1.2.2026121400 | `<release>-dependency-track` (UI), `<release>-dependency-track-api`, PostgreSQL `dependency-track-postgresql` |
| ZAP 2.17.1 | zap 0.0.4 | `<release>-zap` |

DefectDojo and Dependency-Track each bundle a PostgreSQL, and both charts name it
`<release>-postgresql` by default. The stack renames Dependency-Track's to
`dependency-track-postgresql` so the two run side by side in one release. Keep that override.

The stack requests about 4.3 GiB of memory and 1.4 CPU (limits about 13 GiB); Dependency-Track's
API server alone requests 2 GiB.

## Install

```sh
helm install appsec oci://ghcr.io/quenchworks/charts/appsec-stack -n appsec --create-namespace --wait --timeout 15m
```

- DefectDojo: user `admin`, password in Secret `appsec-defectdojo` key `admin-password`.
- Dependency-Track: `admin` / `admin`, which it makes you change on first login.
- ZAP: API key in Secret `appsec-zap` key `api-key`. ZAP answers as its API only when the request's
  Host is one of its names (`appsec-zap`, its Service DNS names, `zap.extraAliases`).

Only scan systems you are authorized to test.

## Findings into DefectDojo

Everything reports into DefectDojo through `POST /api/v2/import-scan/` with an API token
(`POST /api/v2/api-token-auth/`). With `auto_create_context=true` the import creates the product
and engagement it names.

ZAP: run a scan over ZAP's API, fetch `/OTHER/core/other/xmlreport/`, and import it with
`scan_type=ZAP Scan`.

Dependency-Track: upload a CycloneDX SBOM (`PUT /api/v1/bom`), then import
`GET /api/v1/finding/project/<uuid>/export` with
`scan_type=Dependency Track Finding Packaging Format (FPF) Export`. Dependency-Track reports a
vulnerability only after its vulnerability sources are enabled and mirrored (Administration,
Vulnerability Sources: the NVD mirror takes a while on first start). Until then an SBOM yields
components but no findings.

## Values

Each component is configured under its chart's key: `defectdojo`, `dependency-track` and `zap`.
See those charts' READMEs for every value.

## Not included

A shared single PostgreSQL, Dependency-Track's push integration to DefectDojo (configure it in
Dependency-Track's UI with a DefectDojo API key), and scan schedules.

## Release gate

The gate installs this stack into kind as one release and passes only when every image is a
QuenchWorks build, both PostgreSQLs run, ZAP (driven over its API) scans the Dependency-Track UI and
its report imports into DefectDojo with findings, and Dependency-Track processes an uploaded
CycloneDX SBOM into components whose findings export imports into DefectDojo.

The chart depends on the `quench-common`, `defectdojo`, `dependency-track` and `zap` charts from
`oci://ghcr.io/quenchworks/charts`.
