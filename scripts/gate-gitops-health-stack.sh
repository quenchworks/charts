#!/usr/bin/env bash
# gitops-health-stack gate, on the current kind cluster, with a real Argo CD, Flux and External Secrets. The two GitOps
# tools deploy the public podinfo repository. Passes when:
#   - every image is a QuenchWorks build, and the stack may read the objects of the tools but not Secrets,
#   - healthy, suspended and hand-synced objects raise no alert, and each broken one raises exactly its own,
#   - every dashboard query has data,
#   - the alerts end when the broken objects are gone, and a controller without Pods is noticed.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/gitops-health-stack
repo=https://github.com/stefanprodan/podinfo
fail() { echo "::error::$1"; exit 1; }

echo "--- the tools"
for c in "$chart" quench/{argocd,flux,external-secrets}; do helm dependency build "$c" >/dev/null; done
helm install argo quench/argocd -n argocd --create-namespace -f quench/argocd/ci/default-values.yaml --wait --timeout 12m >/dev/null
helm install flux quench/flux -n flux-system --create-namespace -f quench/flux/ci/default-values.yaml --wait --timeout 8m >/dev/null
helm install eso quench/external-secrets -n external-secrets --create-namespace -f quench/external-secrets/ci/default-values.yaml --wait --timeout 8m >/dev/null
kubectl create namespace demo >/dev/null

kubectl apply -f - >/dev/null <<Y
apiVersion: source.toolkit.fluxcd.io/v1
kind: GitRepository
metadata: { name: good, namespace: flux-system }
spec: { interval: 1m, url: $repo, ref: { tag: "6.15.0" } }
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: GitRepository
metadata: { name: no-such-tag, namespace: flux-system }
spec: { interval: 1m, url: $repo, ref: { tag: "0.0.0-none" } }
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: HelmRepository
metadata: { name: oci, namespace: flux-system }
spec: { type: oci, interval: 1m, url: oci://ghcr.io/quenchworks/charts }
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata: { name: flux-good, namespace: flux-system }
spec: { interval: 1m, path: ./kustomize, prune: true, targetNamespace: demo, sourceRef: { kind: GitRepository, name: good } }
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata: { name: flux-bad, namespace: flux-system }
spec: { interval: 1m, path: ./no-such-folder, prune: true, sourceRef: { kind: GitRepository, name: good } }
---
apiVersion: kustomize.toolkit.fluxcd.io/v1
kind: Kustomization
metadata: { name: flux-suspended, namespace: flux-system }
spec: { interval: 1m, path: ./no-such-folder, prune: true, suspend: true, sourceRef: { kind: GitRepository, name: good } }
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata: { name: helm-bad, namespace: flux-system }
spec: { interval: 1m, chart: { spec: { chart: no-such-chart, version: "1.0.0", sourceRef: { kind: HelmRepository, name: oci } } } }
---
apiVersion: argoproj.io/v1alpha1
kind: AppProject
metadata: { name: gate, namespace: argocd }
spec: { sourceRepos: ["*"], destinations: [{ namespace: "*", server: "*" }], clusterResourceWhitelist: [{ group: "*", kind: "*" }] }
---
apiVersion: external-secrets.io/v1
kind: SecretStore
metadata: { name: store-good, namespace: demo }
spec: { provider: { fake: { data: [{ key: /a, value: x }] } } }
---
apiVersion: external-secrets.io/v1
kind: SecretStore
metadata: { name: store-bad, namespace: demo }
spec: { provider: { vault: { server: "http://127.0.0.1:1", path: kv, auth: { tokenSecretRef: { name: no-such-secret, key: token } } } } }
Y
secret() { printf 'apiVersion: external-secrets.io/v1\nkind: ExternalSecret\nmetadata: { name: %s, namespace: demo }\nspec: { refreshInterval: 30s, secretStoreRef: { name: store-good }, target: { name: %s }, data: [{ secretKey: v, remoteRef: { key: %s } }] }\n' "$1" "$1" "$2" | kubectl apply -f - >/dev/null; }
secret secret-good /a; secret secret-bad /no-such-key
app() { # name, path, namespace, image tag, sync by itself
  # without the autoscaler: this cluster has no metrics server, and Argo CD calls such an autoscaler Degraded
  jq -n --arg n "$1" --arg r "$repo" --arg p "$2" --arg ns "$3" --arg t "$4" --argjson auto "$5" '{
    apiVersion: "argoproj.io/v1alpha1", kind: "Application", metadata: {name: $n, namespace: "argocd"},
    spec: {project: "gate", destination: {server: "https://kubernetes.default.svc", namespace: $ns},
      source: {repoURL: $r, targetRevision: "6.15.0", path: $p, kustomize: ({patches: [{target: {kind: "HorizontalPodAutoscaler"},
        patch: "$patch: delete\napiVersion: autoscaling/v2\nkind: HorizontalPodAutoscaler\nmetadata: {name: podinfo}"}]}
        + if $t == "" then {} else {images: ["ghcr.io/stefanprodan/podinfo:" + $t]} end)},
      syncPolicy: (if $auto then {automated: {}} else {} end)}}' | kubectl apply -f - >/dev/null
}
for ns in argo-good argo-by-hand argo-sick; do kubectl create namespace $ns >/dev/null; done
app argo-good kustomize argo-good "" true
app argo-by-hand kustomize argo-by-hand "" false
app argo-bad kustomize no-such-namespace "" true
app argo-no-source no-such-folder argo-good "" true
app argo-sick kustomize argo-sick no-such-tag true

echo "--- the stack"
printf 'alerts: { afterMinutes: 4 }\n' > /tmp/limits.yaml
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" -f /tmp/limits.yaml --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:gitops-health-reader 2>/dev/null || true; }
[ "$(can list applications.argoproj.io)$(can list kustomizations.kustomize.toolkit.fluxcd.io)$(can list externalsecrets.external-secrets.io)" = yesyesyes ] || fail "cannot read the objects"
[ "$(can list secrets)$(can list configmaps)$(can list pods)$(can patch applications.argoproj.io)" = nononono ] || fail "the stack may do more than read the objects"

kubectl port-forward svc/gitops-health-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.name//.controller//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got="" exp; shift; exp="$(printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort -u)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$exp" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5
  done
  echo "expected: $exp"; echo "got: $got"
  q '{__name__=~"gitops:.*"}' | jq -r '.data.result[]|"\(.metric.__name__) \(.metric.problem) \(.metric.kind) \(.metric.name) \(.metric.controller) \(.value[1])"' | sort
  kubectl get applications,kustomizations,helmreleases,gitrepositories,externalsecrets,secretstores -A; return 1
}
want 1200 ChangeNotDeployed/{flux-bad,helm-bad,argo-bad} SourceNotRead/{no-such-tag,argo-no-source} AppUnhealthy/argo-sick SecretNotUpdated/secret-bad SecretStoreNotReached/store-bad || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  e="${e//\$tool/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/gitops | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 7 ] || fail "$n dashboard queries, expected 7"
echo "$n dashboard queries have data"
[ "$(q 'count(gitops:suspended)' | jq -r '.data.result[0].value[1]')" = 1 ] || fail "the suspended object is not seen"
q 'gitops:controller_ready' | jq -r '.data.result[]|"\(.metric.tool) \(.metric.controller): \(.value[1])"' | sort | tee /tmp/controllers
[ "$(wc -l < /tmp/controllers)" -ge 8 ] || fail "expected at least eight controllers"

echo "--- the broken objects are gone, then two controllers"
kubectl -n argocd delete application argo-bad argo-no-source argo-sick >/dev/null
kubectl -n flux-system delete gitrepository/no-such-tag kustomization/flux-bad helmrelease/helm-bad >/dev/null
kubectl -n demo delete externalsecret/secret-bad secretstore/store-bad >/dev/null
want 900 "" || fail "the alerts did not end"
fc="$(kubectl -n flux-system get deploy -l app.kubernetes.io/component=kustomize-controller -o jsonpath='{.items[0].metadata.name}')"
ac="$(kubectl -n argocd get statefulset -l app.kubernetes.io/component=application-controller -o jsonpath='{.items[0].metadata.name}')"
kubectl -n flux-system scale "deploy/$fc" --replicas=0 >/dev/null; kubectl -n argocd scale "statefulset/$ac" --replicas=0 >/dev/null
want 900 "ControllerDown/$fc" "ControllerDown/$ac" || fail "the stopped controllers were not noticed"
if kubectl logs deploy/gitops-health-reader | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "gitops-health-stack gate passed"
