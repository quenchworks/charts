#!/usr/bin/env bash
# appsec-stack install gate. Installs the umbrella as one release into the current kind cluster
# and passes only when:
#   - every image is a QuenchWorks build and both bundled PostgreSQLs run side by side,
#   - ZAP, driven over its API, scans the Dependency-Track UI and its report imports into DefectDojo
#     with findings,
#   - Dependency-Track processes an uploaded CycloneDX SBOM into components, and its findings export
#     imports into DefectDojo.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=appsec rel=appsec

helm dependency build quench/appsec-stack >/dev/null
helm install "$rel" quench/appsec-stack -n "$ns" --create-namespace --wait --timeout 15m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi
kubectl -n "$ns" rollout status statefulset/"$rel"-postgresql --timeout=300s
kubectl -n "$ns" rollout status statefulset/dependency-track-postgresql --timeout=300s
# Both databases are the same chart in one release: each Service must reach only its own pod,
# or DefectDojo's connections land on Dependency-Track's database half the time.
for svc in "$rel"-postgresql dependency-track-postgresql; do
  n="$(kubectl -n "$ns" get endpointslices -l kubernetes.io/service-name="$svc" -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{"\n"}{end}' | grep -c . || true)"
  [ "$n" = 1 ] || { echo "Service $svc has $n endpoints, want 1"; exit 1; }
done

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
kubectl -n "$ns" port-forward svc/"$rel"-defectdojo 8081:8081 >/tmp/pf-dd.log 2>&1 & pids+=($!)
kubectl -n "$ns" port-forward svc/"$rel"-dependency-track 8080:8080 >/tmp/pf-dt.log 2>&1 & pids+=($!)
kubectl -n "$ns" port-forward svc/"$rel"-zap 8090:8080 >/tmp/pf-zap.log 2>&1 & pids+=($!)
sleep 5

# DefectDojo: admin token from the chart's generated password
DD=http://127.0.0.1:8081
pw="$(kubectl -n "$ns" get secret "$rel"-defectdojo -o jsonpath='{.data.admin-password}' | base64 -d)"
for _ in $(seq 1 90); do [ "$(curl -s -o /dev/null -w '%{http_code}' "$DD/login")" = 200 ] && break; sleep 2; done
tok="$(curl -s -H 'Content-Type: application/json' -d "{\"username\":\"admin\",\"password\":\"$pw\"}" "$DD/api/v2/api-token-auth/" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')"
[ -n "$tok" ] || { echo "DefectDojo admin got no token"; exit 1; }
# import into one product/engagement, created on the first import. Runs inside $(...), so errors
# go to stderr or they vanish into the variable.
imp() { # scan_type file -> prints the test id
  curl -s -o /tmp/imp.json -w '%{http_code}' -H "Authorization: Token $tok" -F "scan_type=$1" -F "file=@$2" \
    -F product_type_name=gate -F product_name=gate -F engagement_name=gate -F auto_create_context=true \
    "$DD/api/v2/import-scan/" | grep -qx 201 || { echo "import of $1 failed: $(cat /tmp/imp.json)" >&2; return 1; }
  sed -n 's/.*"test": *\([0-9]*\).*/\1/p' /tmp/imp.json
}

# 1. ZAP scans the Dependency-Track UI through its in-cluster name; the report lands in DefectDojo
key="$(kubectl -n "$ns" get secret "$rel"-zap -o jsonpath='{.data.api-key}' | base64 -d)"
zap() { curl -s -H "Host: $rel-zap" -H "X-ZAP-API-Key: $key" "http://127.0.0.1:8090$1"; }
for _ in $(seq 1 60); do grep -q '"version":"' <<<"$(zap /JSON/core/view/version/)" && break; sleep 5; done
target="http://$rel-dependency-track.$ns.svc:8080/"
sid="$(zap "/JSON/spider/action/scan/?url=$target" | sed -n 's/.*"scan":"\([0-9]*\)".*/\1/p')"
[ -n "$sid" ] || { echo "ZAP spider did not start"; exit 1; }
for _ in $(seq 1 60); do grep -q '"status":"100"' <<<"$(zap "/JSON/spider/view/status/?scanId=$sid")" && break; sleep 3; done
for _ in $(seq 1 60); do grep -q '"recordsToScan":"0"' <<<"$(zap /JSON/pscan/view/recordsToScan/)" && break; sleep 3; done
zap /OTHER/core/other/xmlreport/ > /tmp/zap-report.xml
n_alerts="$(grep -c '<alertitem>' /tmp/zap-report.xml || true)"
echo "ZAP report: $n_alerts alert types for $target"
[ "$n_alerts" -gt 0 ] || { echo "ZAP found nothing; report head:"; head -c 600 /tmp/zap-report.xml; exit 1; }
zt="$(imp "ZAP Scan" /tmp/zap-report.xml)" || exit 1
nf="$(curl -s -H "Authorization: Token $tok" "$DD/api/v2/findings/?test=$zt&limit=1" | sed -n 's/^{"count": *\([0-9]*\).*/\1/p')"
echo "DefectDojo test $zt holds $nf findings from ZAP"
[ "${nf:-0}" -gt 0 ] || { echo "no findings in DefectDojo"; exit 1; }

# 2. Dependency-Track turns an SBOM into components; its findings export lands in DefectDojo
API=http://127.0.0.1:8080/api
for _ in $(seq 1 90); do grep -q '"version"' <<<"$(curl -s "$API/version")" && break; sleep 4; done
newpw="quench-gate-$RANDOM-dtrack"
curl -fsS -o /dev/null -X POST "$API/v1/user/forceChangePassword" --data-urlencode username=admin --data-urlencode password=admin \
  --data-urlencode newPassword="$newpw" --data-urlencode confirmPassword="$newpw"
jwt="$(curl -fsS -X POST "$API/v1/user/login" --data-urlencode username=admin --data-urlencode password="$newpw")"
bom='{"bomFormat":"CycloneDX","specVersion":"1.5","version":1,"components":[
 {"type":"library","group":"org.apache.logging.log4j","name":"log4j-core","version":"2.14.1","purl":"pkg:maven/org.apache.logging.log4j/log4j-core@2.14.1"},
 {"type":"library","name":"lodash","version":"4.17.20","purl":"pkg:npm/lodash@4.17.20"}]}'
up="$(curl -fsS -X PUT "$API/v1/bom" -H "Authorization: Bearer $jwt" -H 'Content-Type: application/json' \
  -d "{\"projectName\":\"gate\",\"projectVersion\":\"1\",\"autoCreate\":true,\"bom\":\"$(printf '%s' "$bom" | base64 -w0)\"}")"
bt="$(sed -n 's/.*"token":"\([^"]*\)".*/\1/p' <<<"$up")"
[ -n "$bt" ] || { echo "BOM upload refused: $up"; exit 1; }
for _ in $(seq 1 60); do grep -q '"processing":false' <<<"$(curl -s "$API/v1/bom/token/$bt" -H "Authorization: Bearer $jwt")" && break; sleep 3; done
puuid="$(curl -fsS "$API/v1/project/lookup?name=gate&version=1" -H "Authorization: Bearer $jwt" | sed -n 's/^{[^}]*"uuid":"\([^"]*\)".*/\1/p')"
comps="$(curl -fsS "$API/v1/component/project/$puuid" -H "Authorization: Bearer $jwt")"
grep -q '"name":"log4j-core"' <<<"$comps" && grep -q '"name":"lodash"' <<<"$comps" || { echo "SBOM components missing: $comps"; exit 1; }
echo "Dependency-Track project $puuid holds both SBOM components"
curl -fsS "$API/v1/finding/project/$puuid/export" -H "Authorization: Bearer $jwt" > /tmp/dt-fpf.json
grep -q '"version"' /tmp/dt-fpf.json || { echo "no findings export: $(head -c 300 /tmp/dt-fpf.json)"; exit 1; }
dt_test="$(imp "Dependency Track Finding Packaging Format (FPF) Export" /tmp/dt-fpf.json)" || { echo "the export was:"; head -c 1500 /tmp/dt-fpf.json; echo; exit 1; }
echo "DefectDojo test $dt_test imported Dependency-Track's findings export"

echo "appsec-stack: two PostgreSQLs side by side, ZAP scan -> DefectDojo ($nf findings), SBOM -> Dependency-Track -> DefectDojo: ok"
