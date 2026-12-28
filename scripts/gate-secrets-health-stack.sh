#!/usr/bin/env bash
# secrets-health-stack gate, on the current kind cluster, with a real case for each alert.
# Passes when:
#   - every image is a QuenchWorks build, and the stack can find Pods but cannot read a Secret,
#   - with no controller in the cluster, NoSecretsController fires,
#   - healthy secrets raise no alert, and broken ones beside them raise exactly theirs,
#   - every dashboard query has data,
#   - a controller that stops raises its alert, and after the repair every alert ends, all without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/secrets-health-stack
fail() { echo "::error::$1"; exit 1; }
tmp="$(mktemp -d)"

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.failingMinutes=2)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" --as system:serviceaccount:default:secrets-health-prometheus 2>/dev/null || true; }
[ "$(can list pods -A)" = yes ] || fail "cannot find the controllers"
[ "$(can get secrets -A)$(can list secrets)$(can list configmaps -A)$(can create pods)" = nononono ] || fail "the stack may do more than it needs"

kubectl port-forward svc/secrets-health-alertmanager 19096:9093 >/dev/null 2>&1 & p1=$!
kubectl port-forward svc/rtest-grafana 13003:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & p2=$!
trap 'kill $p1 $p2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13003/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19096/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.name//.tool//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5; done
  echo "expected: $(tr '\n' ' ' <<<"$2")"; echo "got: $(tr '\n' ' ' <<<"$got")"
  q '{__name__=~"up|.*_status_condition|sealed_secrets_controller_condition_info"}' | jq -c '.data.result[]|[.metric.__name__,.metric.tool,.metric.namespace,.metric.name,.metric.status,.value[1]]'; return 1
}
want 1200 "NoSecretsController/-" || fail "an empty cluster raises no alert"

for c in external-secrets sealed-secrets; do
  helm dependency build "quench/$c" >/dev/null
  helm install "$c" "quench/$c" -n "$c" --create-namespace -f "quench/$c/ci/default-values.yaml" --wait --timeout 10m >/dev/null
done
kubectl create namespace app >/dev/null
objects() { kubectl apply -f - <<'Y'
apiVersion: external-secrets.io/v1
kind: SecretStore
metadata: { name: good-store, namespace: app }
spec: { provider: { fake: { data: [{ key: password, value: one }] } } }
---
apiVersion: external-secrets.io/v1
kind: SecretStore
metadata: { name: bad-store, namespace: app }
spec: { provider: { vault: { server: "http://nowhere.app:8200", path: kv, version: v2, auth: { tokenSecretRef: { name: missing, key: token } } } } }
---
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: { name: good, namespace: app }
spec: { refreshInterval: 1m, secretStoreRef: { name: good-store }, target: { name: good }, data: [{ secretKey: p, remoteRef: { key: password } }] }
---
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: { name: lost, namespace: app }
spec: { refreshInterval: 1m, secretStoreRef: { name: good-store }, target: { name: lost }, data: [{ secretKey: p, remoteRef: { key: no-such-key } }] }
---
apiVersion: external-secrets.io/v1alpha1
kind: PushSecret
metadata: { name: unsent, namespace: app }
spec:
  refreshInterval: 1m
  secretStoreRefs: [{ name: good-store, kind: SecretStore }]
  selector: { secret: { name: no-such-secret } }
  data: [{ match: { secretKey: p, remoteRef: { remoteKey: out } } }]
---
apiVersion: bitnami.com/v1alpha1
kind: SealedSecret
metadata: { name: foreign, namespace: app }
spec: { encryptedData: { p: AgBwbGFpbg== }, template: { metadata: { name: foreign, namespace: app } } }
Y
}
for i in $(seq 30); do objects >"$tmp/o" 2>&1 && break; [ "$i" -lt 30 ] || { cat "$tmp/o"; fail "the test objects were refused"; }; sleep 5; done
# a Sealed Secret that opens, sealed with the key of this cluster
kubectl -n sealed-secrets port-forward svc/sealed-secrets-sealed-secrets 18096:8080 >/dev/null 2>&1 & p3=$!
trap 'kill $p1 $p2 $p3 2>/dev/null || true' EXIT
curl -fsS --retry 20 --retry-all-errors --retry-delay 2 http://127.0.0.1:18096/v1/cert.pem > "$tmp/cert.pem"
python3 - "$tmp/cert.pem" > "$tmp/sealed.yaml" <<'P'
# what kubeseal does: an AES key for one value, wrapped with RSA-OAEP for this namespace and name
import base64, os, struct, sys
from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
pub = x509.load_pem_x509_certificate(open(sys.argv[1], "rb").read()).public_key()
key = AESGCM.generate_key(256)
wrapped = pub.encrypt(key, padding.OAEP(padding.MGF1(hashes.SHA256()), hashes.SHA256(), b"app/opens"))
blob = struct.pack(">H", len(wrapped)) + wrapped + AESGCM(key).encrypt(bytes(12), b"one", None)
print('{"apiVersion":"bitnami.com/v1alpha1","kind":"SealedSecret","metadata":{"name":"opens","namespace":"app"},"spec":{"encryptedData":{"p":"%s"},"template":{"metadata":{"name":"opens","namespace":"app"}}}}' % base64.b64encode(blob).decode())
P
kubectl apply -f "$tmp/sealed.yaml" >/dev/null
for s in good opens; do
  for i in $(seq 60); do [ "$(kubectl -n app get secret "$s" -o jsonpath='{.data.p}' 2>/dev/null | base64 -d)" = one ] && break; [ "$i" -lt 60 ] || { kubectl -n app get externalsecret,sealedsecret -o yaml; fail "the healthy secret $s was not made"; }; sleep 3; done
done

broken="$(printf '%s\n' PushSecretFails/unsent SealedSecretFails/foreign SecretNotSynced/lost SecretStoreFails/bad-store)"
want 1200 "$broken" || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  case "$e" in *SecretsControllerDown*) want_data=0 ;; *) want_data=1 ;; esac
  # Prometheus reads every 30 seconds
  for i in $(seq 12); do q "$e" > "$tmp/q.json"; [ "$(jq '.data.result|length' "$tmp/q.json")" -ge $want_data ] && break; [ "$i" -lt 12 ] || fail "no data for the dashboard query: $e"; sleep 10; done
  n=$((n+1))
done < <(gf http://127.0.0.1:13003/api/dashboards/uid/secrets | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 13 ] || fail "$n dashboard queries, expected 13"
echo "$n dashboard queries answer"

# the repair, and a controller that stops. External Secrets 3.0.0 keeps reporting a deleted PushSecret (README), so this one
# gets the secret it misses
before="$(kubectl get pod secrets-health-prometheus-0 -o jsonpath='{.metadata.uid}')"
kubectl -n app create secret generic no-such-secret --from-literal=p=one >/dev/null
kubectl -n app delete secretstore bad-store >/dev/null; kubectl -n app delete sealedsecret foreign >/dev/null
kubectl -n app patch externalsecret lost --type json -p '[{"op":"replace","path":"/spec/data/0/remoteRef/key","value":"password"}]' >/dev/null
want 900 "" || fail "the alerts did not end"
kubectl -n sealed-secrets scale deployment --all --replicas 0 >/dev/null
want 1200 "SecretsControllerDown/sealed-secrets" || fail "a stopped controller raises no alert"
kubectl -n sealed-secrets scale deployment --all --replicas 1 >/dev/null
want 900 "" || fail "the alert of the controller did not end"
[ "$(kubectl get pod secrets-health-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
# a first alert can come before Alertmanager is up: the steps above prove that alerts arrive
if kubectl logs secrets-health-prometheus-0 | grep -iE "forbidden|level=error" | grep -v "Error sending alerts"; then fail "Prometheus reports an error"; fi
echo "secrets-health-stack gate passed"
