#!/usr/bin/env bash
# ingress-health-stack gate, on the current kind cluster, with a real ingress-nginx, Traefik and Envoy Gateway. Passes when:
#   - every image is a QuenchWorks build, and the stack may list Pods but nothing else,
#   - behind all three, the failing and the slow site raise exactly their alerts, and the good and quiet ones none,
#   - every dashboard query has data,
#   - a site that loses its visitors and a refused nginx configuration are noticed, and repaired trouble ends,
#   - a removed gateway and one that stops counting are noticed, without an alert for each of their sites,
#   - a new rule takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/ingress-health-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

echo "--- three gateways"
for c in "$chart" quench/{ingress-nginx,traefik,gateway-api-crds,envoy-gateway}; do helm dependency build "$c" >/dev/null; done
nginx=(-n edge --create-namespace --set controller.service.type=ClusterIP --wait --timeout 8m)
helm install ing quench/ingress-nginx "${nginx[@]}" --set controller.metrics.enabled=true >/dev/null
helm install tr quench/traefik -n edge --set metrics.enabled=true --wait --timeout 8m >/dev/null
helm install crds quench/gateway-api-crds -n edge --wait >/dev/null
helm install eg quench/envoy-gateway -n edge --wait --timeout 8m >/dev/null
proxy_image="$(helm get values eg -n edge -a -o json | jq -er '.envoyProxy.image|.repository+"@"+.digest')"

kubectl create namespace sites >/dev/null
{
cat <<Y
apiVersion: v1
kind: ConfigMap
metadata: { name: app, namespace: sites }
data:
  site: |
    #!/bin/sh
    case "\$QUERY_STRING" in bad) printf 'Status: 500 Internal Server Error\r\n';; slow) sleep 3;; esac
    printf 'Content-Type: text/plain\r\n\r\n%s\n' "\$QUERY_STRING"
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: app, namespace: sites }
spec:
  selector: { matchLabels: { app: app } }
  template:
    metadata: { labels: { app: app } }
    spec:
      containers: [{ name: app, image: "$BB", command: [busybox, httpd, -f, -p, "8080", -h, /www], volumeMounts: [{ name: app, mountPath: /www/cgi-bin }] }]
      volumes: [{ name: app, configMap: { name: app, defaultMode: 0755 } }]
---
apiVersion: v1
kind: Service
metadata: { name: app, namespace: sites }
spec: { selector: { app: app }, ports: [{ port: 80, targetPort: 8080 }] }
---
apiVersion: gateway.envoyproxy.io/v1alpha1
kind: EnvoyProxy
metadata: { name: clusterip, namespace: sites }
spec:
  provider:
    type: Kubernetes
    kubernetes:
      envoyService: { type: ClusterIP }
      envoyDeployment: { container: { image: "$proxy_image" } }
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata: { name: eg }
spec:
  controllerName: gateway.envoyproxy.io/gatewayclass-controller
  parametersRef: { group: gateway.envoyproxy.io, kind: EnvoyProxy, name: clusterip, namespace: sites }
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: { name: web, namespace: sites }
spec:
  gatewayClassName: eg
  listeners:
    - { name: good, protocol: HTTP, port: 81 }
    - { name: bad, protocol: HTTP, port: 82 }
    - { name: slow, protocol: HTTP, port: 83 }
    - { name: quiet, protocol: HTTP, port: 84 }
Y
for s in good bad slow quiet; do
  printf -- '---\napiVersion: gateway.networking.k8s.io/v1\nkind: HTTPRoute\nmetadata: { name: %s, namespace: sites }\nspec: { parentRefs: [{ name: web, sectionName: %s }], rules: [{ backendRefs: [{ name: app, port: 80 }] }] }\n' "$s" "$s"
  for c in nginx traefik; do
    printf -- '---\napiVersion: networking.k8s.io/v1\nkind: Ingress\nmetadata: { name: %s-%s, namespace: sites }\nspec: { ingressClassName: %s, rules: [{ host: %s.test, http: { paths: [{ path: /, pathType: Prefix, backend: { service: { name: app, port: { number: 80 } } } }] } }] }\n' "$s" "$c" "$c" "$s"
  done
done
} > /tmp/sites.yaml
# the webhook of ingress-nginx can refuse calls for a moment after its Pod is ready
for i in $(seq 20); do kubectl apply -f /tmp/sites.yaml >/tmp/apply.log 2>&1 && break; [ "$i" -lt 20 ] || { cat /tmp/apply.log; fail "the sites were refused"; }; sleep 5; done
kubectl -n sites rollout status deployment/app --timeout=180s >/dev/null
kubectl -n sites wait gateway/web --for=condition=Programmed --timeout=300s >/dev/null
envoy="$(kubectl get svc -A -l gateway.envoyproxy.io/owning-gateway-name=web -o jsonpath='{.items[0].metadata.name}.{.items[0].metadata.namespace}')"

# three visitors of one site, one for each gateway: name of the client, site, what the app is asked to do
visit() {
  local port; case "$2" in good) port=81;; bad) port=82;; slow) port=83;; quiet) port=84;; esac
  local go="g() { while :; do wget -q -T 10 -O /dev/null --header 'Host: $2.test' \"http://\$1/cgi-bin/site?$3\"; sleep 0.3; done; }; g ing-ingress-nginx-controller.edge & g tr-traefik.edge & g $envoy:$port & wait"
  jq -n --arg n "$1" --arg i "$BB" --arg c "$go" '{apiVersion:"apps/v1",kind:"Deployment",metadata:{name:$n,namespace:"sites"},spec:{selector:{matchLabels:{app:$n}},template:{metadata:{labels:{app:$n}},spec:{terminationGracePeriodSeconds:1,containers:[{name:"c",image:$i,command:["sh","-c",$c]}]}}}}' | kubectl apply -f - >/dev/null
}
visit good good good; visit bad bad bad; visit slow slow slow; visit quiet quiet good

echo "--- the stack"
flags=(-f "$chart/ci/default-values.yaml" --set alerts.failingAfterMinutes=2 --set alerts.silentAfterMinutes=1)
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:ingress-health-prometheus 2>/dev/null || true; }
[ "$(can list pods)" = yes ] || fail "cannot find the gateways"
[ "$(can list secrets)$(can list configmaps)$(can delete pods)$(can create pods --subresource=exec)" = nononono ] || fail "the stack may do more than list Pods"

kubectl port-forward svc/ingress-health-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
# "SiteFailing/envoy/bad": Traefik names a site sites-bad-traefik-bad-test@kubernetes, Envoy sites/web/http-10082
alerts() {
  curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true&inhibited=false' \
    | jq -r '.[].labels|[.alertname,.gateway//"-",.site//"-"]|join("/")' \
    | sed -E 's#/sites/web/https?-(100)?81$#/good#; s#/sites/web/https?-(100)?82$#/bad#; s#/sites/web/https?-(100)?83$#/slow#; s#/sites/web/https?-(100)?84$#/quiet#; s#/[^/]*(good|bad|slow|quiet)[^/]*$#/\1#' | LC_ALL=C sort -u
}
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got="" exp; shift; exp="$(printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort -u)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$exp" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5
  done
  echo "expected: $exp"; echo "got: $got"
  q 'site:requests:rate5m' | jq -r '.data.result[]|"\(.metric.gateway) \(.metric.site) \(.value[1])"'
  q 'up{job="gateways"}' | jq -c '.data.result[]|[.metric,.value[1]]'
  return 1
}
want 1200 SiteFailing/{ingress-nginx,traefik,envoy}/bad SiteSlow/{ingress-nginx,traefik,envoy}/slow || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  e="${e//\$gateway/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/sites | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 10 ] || fail "$n dashboard queries, expected 10"
echo "$n dashboard queries have data"
q 'site:requests:rate5m * 60' | jq -r '.data.result[]|"\(.metric.gateway) \(.metric.site) \(.value[1])"'
[ "$(q 'count(site:requests:rate5m > 0)' | jq -r '.data.result[0].value[1]')" = 12 ] || fail "expected four sites behind each of three gateways"

echo "--- bad and slow are repaired, quiet loses its visitors, nginx gets a broken setting"
visit bad bad good; visit slow slow good
until [ "$(q 'count(site:requests:rate5m{site=~".*(quiet|84).*"} offset 7m * 60 > 30)' | jq -r '.data.result[0].value[1]')" = 3 ]; do sleep 15; [ $SECONDS -lt 3000 ] || fail "quiet had no visitors"; done
kubectl -n sites scale deployment/quiet --replicas=0 >/dev/null
kubectl -n edge patch configmap ing-ingress-nginx-controller --type merge -p '{"data":{"main-snippet":"this_is_no_setting on;"}}' >/dev/null
want 1500 SiteSilent/{ingress-nginx,traefik,envoy}/quiet ConfigRefused/ingress-nginx/- || fail "the wrong alerts are active"

echo "--- repaired; then Traefik is gone and nginx stops counting"
kubectl -n edge patch configmap ing-ingress-nginx-controller --type merge -p '{"data":{"main-snippet":null}}' >/dev/null
kubectl -n sites scale deployment/quiet --replicas=1 >/dev/null
want 900 "" || fail "the alerts did not end"
kubectl -n edge scale deployment/tr-traefik --replicas=0 >/dev/null
helm upgrade ing quench/ingress-nginx "${nginx[@]}" >/dev/null
before="$(kubectl get pod ingress-health-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set-json 'ruleGroups=[{"name":"mine","rules":[{"alert":"Mine","expr":"vector(1)"}]}]' --wait --timeout 10m >/dev/null
want 1200 GatewayGone/traefik/- RequestsNotCounted/ingress-nginx/- Mine/-/- || fail "the wrong alerts are active"
[ "$(kubectl get pod ingress-health-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
echo "ingress-health-stack gate passed"
