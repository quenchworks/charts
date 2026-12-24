#!/usr/bin/env bash
# certificate-stack gate, on the current kind cluster, with a real TLS server for each case. Passes when:
#   - every image is a QuenchWorks build, and the stack may list Ingresses but not read Secrets or Pods,
#   - the hosts of Ingresses and of "sites" are checked; a plain HTTP host and a wildcard host are left alone,
#   - the expiring, the expired and the unreachable host each raise their alert, and the two healthy ones raise none,
#   - serving a new certificate ends the alert, and a changed limit takes effect without a restart.
set -euo pipefail
NGINX=ghcr.io/quenchworks/images/nginx@sha256:3d4d539071803b0693847e46e03d8f9ff8dcaca46b03e6aadcb2e9126b703074
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/certificate-stack
fail() { echo "::error::$1"; exit 1; }

# --- certificates: a small CA, because only "openssl ca" sets both dates freely
w="$(mktemp -d)"
( cd "$w"; mkdir ca; : > ca/index; echo 01 > ca/serial
  printf '[ca]\ndefault_ca=d\n[d]\ndatabase=ca/index\nserial=ca/serial\nnew_certs_dir=ca\ndefault_md=sha256\npolicy=p\nunique_subject=no\n[p]\ncommonName=supplied\n' > ca.cnf
  openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -subj /CN=gate-ca -days 365 2>/dev/null )
cert() { # name, days until the end
  ( cd "$w"; openssl req -newkey rsa:2048 -nodes -keyout "$1.key" -out "$1.csr" -subj "/CN=$1" 2>/dev/null
    openssl ca -batch -config ca.cnf -cert ca.pem -keyfile ca.key -in "$1.csr" -out "$1.pem" -notext \
      -startdate 20200101000000Z -enddate "$(date -u -d "$2 days" +%Y%m%d%H%M%SZ)" 2>/dev/null )
}
cert good 90; cert soon 5; cert old -3; cert listed 80
secret() { kubectl -n work create secret generic certs --from-file="$w" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }

kubectl create namespace work >/dev/null
rm -rf "$w/ca"; secret
{ echo 'pid /tmp/pid; error_log stderr; events {} http { access_log off; client_body_temp_path /tmp/a; proxy_temp_path /tmp/b; fastcgi_temp_path /tmp/c; uwsgi_temp_path /tmp/d; scgi_temp_path /tmp/e;'
  for n in good soon old listed; do echo "server { listen 8443 ssl; server_name $n.work.svc.cluster.local; ssl_certificate /certs/$n.pem; ssl_certificate_key /certs/$n.key; return 200; }"; done
  echo '}'; } > /tmp/nginx.conf
kubectl -n work create configmap nginx --from-file=nginx.conf=/tmp/nginx.conf >/dev/null
kubectl -n work apply -f - >/dev/null <<Y
apiVersion: apps/v1
kind: Deployment
metadata: { name: web }
spec:
  selector: { matchLabels: { app: web } }
  template:
    metadata: { labels: { app: web } }
    spec:
      containers:
        - name: nginx
          image: "$NGINX"
          command: [nginx, -c, /conf/nginx.conf, -g, "daemon off;"]
          readinessProbe: { tcpSocket: { port: 8443 } }
          volumeMounts: [{ name: conf, mountPath: /conf }, { name: certs, mountPath: /certs }, { name: tmp, mountPath: /tmp }]
      volumes: [{ name: conf, configMap: { name: nginx } }, { name: certs, secret: { secretName: certs } }, { name: tmp, emptyDir: {} }]
Y
for n in good soon old; do kubectl -n work create service clusterip "$n" --tcp=443:8443 >/dev/null; kubectl -n work patch service "$n" -p '{"spec":{"selector":{"app":"web"}}}' >/dev/null; done
kubectl -n work create service clusterip listed --tcp=9443:8443 >/dev/null; kubectl -n work patch service listed -p '{"spec":{"selector":{"app":"web"}}}' >/dev/null
kubectl -n work rollout status deployment/web --timeout=180s >/dev/null
for n in good soon old gone; do kubectl -n work create ingress "$n" --rule="$n.work.svc.cluster.local/=$n:443,tls=$n" --rule="$n.work.svc.cluster.local/api=$n:443,tls=$n" >/dev/null; done
kubectl -n work create ingress wild --rule="*.work.svc.cluster.local/=good:443,tls=good" >/dev/null
kubectl -n work create ingress plain --rule="plain.work.svc.cluster.local/=good:443" >/dev/null

helm dependency build "$chart" >/dev/null
flags=(-f "$chart/ci/default-values.yaml" --set alerts.unreachableMinutes=2 --set 'sites={listed.work.svc.cluster.local:9443}')
helm install rtest "$chart" "${flags[@]}" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:certificate-prometheus 2>/dev/null || true; }
[ "$(can list ingresses.networking.k8s.io)" = yes ] || fail "cannot list Ingresses"
[ "$(can get secrets)$(can list secrets)$(can list pods)" = nonono ] || fail "the stack may do more than list Ingresses"

kubectl port-forward svc/certificate-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true; rm -rf "$w"' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.instance//"-"|split(".")[0])' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5; done
  echo "expected: $2"; echo "got: $got"; q '{__name__=~"probe_.+|up"}' | jq -c '.data.result[]|[.metric,.value[1]]'; return 1
}
all=$'CertificateExpired/old\nCertificateExpiresSoon/soon\nCertificateNotChecked/gone'
want 600 "$all" || fail "the wrong alerts are active"
hosts="$(q probe_success | jq -r '.data.result[].metric.instance' | LC_ALL=C sort | tr '\n' ' ')"
echo "checked: $hosts"
[ "$hosts" = "gone.work.svc.cluster.local:443 good.work.svc.cluster.local:443 listed.work.svc.cluster.local:9443 old.work.svc.cluster.local:443 soon.work.svc.cluster.local:443 " ] || fail "the wrong hosts are checked"
days="$(q '(probe_ssl_earliest_cert_expiry{ingress="good"} - time()) / 86400' | jq -r '.data.result[0].value[1]|tonumber|round')"
[ "$days" = 90 ] || fail "the healthy certificate has $days days left, not 90"

n=0
while IFS= read -r e; do
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/certificates | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 7 ] || fail "$n dashboard queries, expected 7"
echo "$n dashboard queries have data"

# renew both, and take the unreachable host away
mkdir "$w/ca"; : > "$w/ca/index"; echo 10 > "$w/ca/serial"; cert soon 90; cert old 90; rm -rf "$w/ca"; secret
kubectl -n work rollout restart deployment/web >/dev/null; kubectl -n work rollout status deployment/web --timeout=180s >/dev/null
kubectl -n work delete ingress gone >/dev/null
want 900 "" || fail "the alerts did not end"

before="$(kubectl get pod certificate-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" "${flags[@]}" --set alerts.expiresWithinDays=85 --wait --timeout 10m >/dev/null
want 600 "CertificateExpiresSoon/listed" || fail "the new limit has no effect"
[ "$(kubectl get pod certificate-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"
echo "certificate-stack gate passed"
