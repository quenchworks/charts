#!/usr/bin/env bash
# dns-health-stack gate, on the current kind cluster, with a receiver outside of it. Passes when:
#   - every image is a QuenchWorks build, and the stack may list Pods and Services in kube-system but nothing else,
#   - a healthy cluster raises no alert, and every dashboard query has data,
#   - broken upstream DNS, a slow Pod, errors for one zone and a refused Corefile raise exactly their alerts, repairs end them,
#   - DNS is switched off for the whole cluster, and the message still arrives outside.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/dns-health-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

echo "--- a receiver outside the cluster"
box="$(mktemp -d)"; mkdir -p "$box/cgi-bin"; chmod 755 "$box" "$box/cgi-bin"
printf '#!/bin/sh\ncat >> /tmp/inbox\necho >> /tmp/inbox\nprintf "Status: 200 OK\\r\\n\\r\\n"\n' > "$box/cgi-bin/hook"; chmod 755 "$box/cgi-bin/hook"
docker rm -f qw-dns-inbox >/dev/null 2>&1 || true
docker run -d --rm --name qw-dns-inbox --network kind -m 64m --cpus 0.5 --tmpfs /tmp:mode=1777 -v "$box:/www:ro" --entrypoint /bin/sh "$BB" -c 'exec busybox httpd -f -p 8080 -h /www' >/dev/null
trap 'kill $(jobs -p) 2>/dev/null || true; docker rm -f qw-dns-inbox >/dev/null 2>&1 || true' EXIT

echo "--- the stack"
[ -d "$chart/charts" ] || helm dependency build "$chart" >/dev/null
cat > /tmp/dns-values.yaml <<'Y'
outsideName: outside.test
alertmanager:
  alertmanagerConfig: |
    route: { receiver: inbox, group_wait: 5s, group_interval: 15s, group_by: [alertname] }
    inhibit_rules:
      - source_matchers: ['alertname = "ClusterDnsDown"']
        target_matchers: ['alertname =~ "DnsPodBroken|OutsideNamesFail|DnsSlow|DnsErrors"']
      - source_matchers: ['alertname = "OutsideNamesFail"']
        target_matchers: ['alertname = "DnsErrors"']
    receivers: [{ name: inbox, webhook_configs: [{ url: "http://qw-dns-inbox:8080/cgi-bin/hook" }] }]
Y
# corefile [extra line for the forwarded zone] [extra server block]: outside.test is answered here, so no test needs the internet
corefile() {
  kubectl -n kube-system create configmap coredns --dry-run=client -o yaml --from-literal=Corefile=".:53 {
    errors
    health
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {
      pods insecure
      fallthrough in-addr.arpa ip6.arpa
    }
    prometheus :9153
    ${1:-hosts {
      192.0.2.1 outside.test
      fallthrough
    \}}
    cache 5
    forward . /etc/resolv.conf
    reload 5s 1s
  }
  ${2:-}" | kubectl apply -f - >/dev/null 2>&1
}
corefile
kubectl -n kube-system rollout restart deployment/coredns >/dev/null
kubectl -n kube-system rollout status deployment/coredns --timeout=180s >/dev/null
helm install rtest "$chart" -f /tmp/dns-values.yaml --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" --as system:serviceaccount:default:dns-health-prometheus 2>/dev/null || true; }
[ "$(can list pods -n kube-system)$(can list services -n kube-system)$(can list pods -n default)" = yesyesyes ] || fail "cannot find the DNS servers"
[ "$(can list secrets -n kube-system)$(can list configmaps -n kube-system)$(can delete pods -n kube-system)$(can list pods -A)" = nononono ] || fail "the stack may do too much"

kubectl port-forward svc/dns-health-alertmanager 19093:9093 >/dev/null 2>&1 &
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 &
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true&inhibited=false' | jq -r '.[].labels.alertname' | LC_ALL=C sort -u; }
want() { # seconds, expected alerts
  local end=$((SECONDS+$1)) got="" exp; shift; exp="$(printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort -u)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$exp" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5
  done
  echo "expected: $exp"; echo "got: $got"
  q '{__name__=~"probe_success|probe_duration_seconds|coredns_reload_failed_total|up"}' | jq -c '.data.result[]|[.metric,.value[1]]'
  return 1
}
until [ "$(q 'min(probe_success)' | jq -r '.data.result[0].value[1]')" = 1 ] && [ "$(q 'count(probe_success)' | jq -r '.data.result[0].value[1]')" = 5 ] && [ "$(q 'count(rate(coredns_dns_requests_total[5m]))' | jq '.data.result|length')" = 1 ]; do
  sleep 5; [ $SECONDS -lt 900 ] || { q probe_success | jq -c '.data.result[]|[.metric,.value[1]]'; fail "the five questions are not answered"; }
done
n=0
while IFS= read -r e; do
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/dns-health | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 13 ] || fail "$n dashboard queries, expected 13"
echo "$n dashboard queries have data"
[ -z "$(alerts)" ] || fail "a healthy cluster raises $(alerts)"

echo "--- the DNS servers behind the cluster do not answer"
corefile "forward outside.test 192.0.2.53"
want 600 OutsideNamesFail || fail "the wrong alerts are active"
corefile
want 600 "" || fail "the alert did not end"

echo "--- one zone fails and every DNS Pod is slow"
corefile "" "corp.test:53 {
    errors
    prometheus :9153
    forward . 127.0.0.1:1
  }
  kubernetes.default.svc.cluster.local:53 {
    erratic {
      drop 0
      truncate 0
      delay 1 500ms
    }
  }"
kubectl create deployment asker --image="$BB" -- /bin/sh -c 'while :; do nslookup -type=a app.corp.test >/dev/null 2>&1; sleep 0.5; done' >/dev/null
want 1200 DnsErrors DnsSlow || fail "the wrong alerts are active"
kubectl delete deployment asker >/dev/null
corefile
want 900 "" || fail "the alerts did not end"

echo "--- a Corefile with a mistake"
corefile "this_is_no_plugin"
want 600 DnsConfigRefused || fail "the wrong alerts are active"
corefile

echo "--- DNS is off in the whole cluster"
docker exec qw-dns-inbox sh -c 'cat /tmp/inbox' > /tmp/inbox-before; ! grep -q ClusterDnsDown /tmp/inbox-before || fail "told too early"
kubectl -n kube-system scale deployment/coredns --replicas=0 >/dev/null
end=$((SECONDS+600))
until docker exec qw-dns-inbox sh -c 'grep -c "ClusterDnsDown" /tmp/inbox' >/dev/null 2>&1; do sleep 5; [ $SECONDS -lt $end ] || { alerts; kubectl logs statefulset/dns-health-alertmanager --tail=20; fail "no message arrived while DNS was down"; }; done
echo "the message arrived outside while cluster DNS was down"
[ "$(q 'max(probe_success{job="dns-service"})' | jq -r '.data.result[0].value[1]')" = 0 ] || fail "the dashboard has no data while DNS is down"
kubectl -n kube-system scale deployment/coredns --replicas=2 >/dev/null
end=$((SECONDS+600))
until ! alerts | grep ClusterDnsDown >/dev/null; do sleep 5; [ $SECONDS -lt $end ] || fail "the alert did not end"; done
echo "dns-health-stack gate passed"
