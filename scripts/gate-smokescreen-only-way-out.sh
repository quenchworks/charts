#!/usr/bin/env bash
# smokescreen gate for allowedDomains and onlyWayOut, on the current kind cluster. A pod in the namespace shop has to
#   - reach the outside directly before the chart closes the namespace, or the test proves nothing,
#   - then reach it through the proxy only, and there only the listed names, over HTTPS and HTTP,
#   - still reach a service in another namespace of the cluster.
# egressAcl has to apply its default rule to a client without a certificate.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/smokescreen
fail() { echo "::error::$1"; kubectl -n egress logs deploy/way-smokescreen --tail=15 || true; exit 1; }
helm dependency build "$chart" >/dev/null
if helm template x "$chart" -n shop --set 'onlyWayOut.namespaces={shop}' >/dev/null 2>&1; then fail "the proxy can close its own namespace"; fi

kubectl create namespace shop; kubectl create namespace egress; kubectl create namespace other
kubectl -n other create deployment web --image=ghcr.io/quenchworks/images/caddy:2.11.9 --port=8000 -- /usr/bin/caddy respond --listen :8000 in-cluster
kubectl -n other expose deployment web --port=8000
kubectl -n shop run app --image=curlimages/curl:8.17.0 --restart=Never --command -- sleep 3600
kubectl -n shop wait --for=condition=ready pod/app --timeout=180s
kubectl -n other rollout status deployment/web --timeout=180s
app() { kubectl -n shop exec app -- curl -s -o /dev/null --max-time 15 -w '%{http_code}/%{http_connect}' "$@" 2>/dev/null || true; }
P=http://way-smokescreen.egress.svc:4750
want() { # <name> <expected> <curl arguments>
  local got i; for i in 1 2 3 4 5; do got="$(app "${@:3}")"; [ "$got" = "$2" ] && { echo "$1: $got"; return; }; sleep 3; done; fail "$1: got $got, want $2"
}
want "direct, before" 200/000 https://example.com/
helm install way "$chart" -n egress --set 'allowedDomains={example.com}' --set 'onlyWayOut.namespaces={shop}' --wait --timeout 5m >/dev/null
want "direct" 000/000 https://example.com/
want "direct by address" 000/000 http://1.1.1.1/
want "proxy, listed name" 200/200 -x "$P" https://example.com/
want "proxy, listed name over HTTP" 200/000 -x "$P" http://example.com/
want "proxy, another name" 000/407 -x "$P" https://github.com/
want "proxy, another name over HTTP" 407/000 -x "$P" http://github.com/
want "in the cluster" 200/000 http://web.other.svc:8000/

helm upgrade way "$chart" -n egress --set 'onlyWayOut.namespaces={shop}' --wait --timeout 5m -f - >/dev/null <<'Y'
egressAcl:
  version: v1
  services: []
  default: { name: default, project: other, action: enforce, allowed_domains: ["*.github.com"] }
Y
kubectl -n egress rollout status deployment/way-smokescreen --timeout=120s >/dev/null
want "egressAcl, listed name" 200/200 -x "$P" https://api.github.com/
want "egressAcl, another name" 000/407 -x "$P" https://example.com/
echo "smokescreen: a closed namespace gets out through the proxy only, and only to the listed names: ok"
