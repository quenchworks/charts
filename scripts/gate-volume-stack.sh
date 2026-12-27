#!/usr/bin/env bash
# volume-stack gate, on the current kind cluster, with a 64 MiB volume on a real NFS server. Passes when:
#   - every image is a QuenchWorks build, and the stack may read node metrics but not Pods, Secrets or nodes/proxy,
#   - the half-empty volume is on the dashboard with its real size and raises nothing,
#   - filling it raises VolumeAlmostFull in Alertmanager, and freeing it ends the alert,
#   - a changed limit takes effect without a restart.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/volume-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 3 ] || fail "expected three images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:volume-prometheus 2>/dev/null || true; }
[ "$(can list nodes)$(can get nodes --subresource=metrics)" = yesyes ] || fail "cannot read node metrics"
[ "$(can get nodes --subresource=proxy)$(can list pods)$(can list secrets)" = nonono ] || fail "the stack may do more than read node metrics"

# Kubernetes' own e2e NFS server, on a disk of 64 MiB
kubectl create namespace nfs-gate >/dev/null
kubectl -n nfs-gate apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Pod
metadata: { name: nfs-server, labels: { app: nfs-server } }
spec:
  containers:
    - name: nfs
      image: registry.k8s.io/e2e-test-images/volume/nfs:1.5
      args: ["-G", "777", "/exports"]
      securityContext: { privileged: true }
      ports: [{ containerPort: 2049, name: nfs }]
      volumeMounts: [{ name: exports, mountPath: /exports }]
  volumes: [{ name: exports, emptyDir: { medium: Memory, sizeLimit: 64Mi } }]
---
apiVersion: v1
kind: Service
metadata: { name: nfs-server }
spec:
  selector: { app: nfs-server }
  ports: [{ name: nfs, port: 2049 }]
Y
nfs() { kubectl -n nfs-gate exec nfs-server -- "$@"; }
kubectl -n nfs-gate wait --for=condition=Ready pod/nfs-server --timeout=180s >/dev/null
# The image asks nfsd for NFSv2, which current kernels lack, and then starts no threads: start them.
for _ in $(seq 30); do nfs cat /proc/fs/nfsd/versions >/dev/null 2>&1 && break; sleep 2; done
[ "$(nfs cat /proc/fs/nfsd/threads)" != 0 ] || nfs rpc.nfsd 8
helm install nfs oci://ghcr.io/quenchworks/charts/csi-driver-nfs -n csi-nfs --create-namespace --wait --timeout 5m \
  --set mountPermissions=0777 --set storageClass.create=true --set storageClass.name=qw-nfs \
  --set storageClass.server=nfs-server.nfs-gate.svc.cluster.local --set storageClass.share=/ >/dev/null
kubectl create namespace work >/dev/null
kubectl -n work apply -f - >/dev/null <<Y
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: data }
spec:
  storageClassName: qw-nfs
  accessModes: [ReadWriteMany]
  resources: { requests: { storage: 64Mi } }
---
apiVersion: v1
kind: Pod
metadata: { name: app }
spec:
  terminationGracePeriodSeconds: 1
  securityContext: { runAsUser: 1001, runAsGroup: 1001, runAsNonRoot: true }
  containers: [{ name: c, image: "$BB", command: [sleep, "7200"], volumeMounts: [{ name: d, mountPath: /data }] }]
  volumes: [{ name: d, persistentVolumeClaim: { claimName: data } }]
Y
kubectl -n work wait --for=condition=Ready pod/app --timeout=300s >/dev/null
fill() { kubectl -n work exec app -- dd if=/dev/zero of=/data/fill bs=1M count="$1" 2>/dev/null; }
fill 30

kubectl port-forward svc/volume-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query | jq -r '.data.result[]?.value[1]'; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.persistentvolumeclaim//"-")' | sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got=""
  while [ $SECONDS -lt $end ]; do got="$(alerts)"; [ "$got" = "$2" ] && { echo "alerts: ${got:-none}"; return 0; }; sleep 5; done
  echo "expected: $2"; echo "got: $got"
  for m in 0 2 4 6 8; do echo "free bytes ${m}m ago: $(q "kubelet_volume_stats_available_bytes offset ${m}m"), alert: $(q "ALERTS offset ${m}m")"; done; q 'up{job="kubelet"}'
  curl -sS 'http://127.0.0.1:19093/api/v2/alerts'; return 1
}
size=""
for _ in $(seq 60); do size="$(q 'kubelet_volume_stats_capacity_bytes{namespace="work",persistentvolumeclaim="data"}')"; [ -n "$size" ] && break; sleep 5; done
echo "measured size: ${size:-nothing}"
[ "${size:-0}" = 67108864 ] || fail "the volume is not measured with its real size"
sleep 100
want 10 "" || fail "a half-empty volume raised an alert"

gf http://127.0.0.1:13000/api/dashboards/uid/volumes > /tmp/dash.json
n=0
while IFS= read -r e; do
  # "With an alert" and "Full in" are empty while nothing is wrong: they only have to be valid
  gf -G --data-urlencode "query=${e//\$namespace/.*}" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query > /tmp/q.json
  [ "$(jq -r .status /tmp/q.json)" = success ] || fail "bad dashboard query: $e"
  case "$e" in *ALERTS*|*deriv*) ;; *) [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e" ;; esac
  n=$((n+1))
done < <(jq -r '.dashboard.panels[].targets[].expr' /tmp/dash.json)
[ "$n" -ge 9 ] || fail "only $n dashboard queries"
echo "$n dashboard queries work"

fill 60
# the kubelet of a CI runner can take 10 minutes to measure an NFS volume again
want 1800 "VolumeAlmostFull/data" || fail "a full volume raised no alert"
fill 30
want 900 "" || fail "the alert did not end"

before="$(kubectl get pod volume-prometheus-0 -o jsonpath='{.metadata.uid}')"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set alerts.freePercent=80 --wait --timeout 10m >/dev/null
want 600 "VolumeAlmostFull/data" || fail "the new limit has no effect"
[ "$(kubectl get pod volume-prometheus-0 -o jsonpath='{.metadata.uid}')" = "$before" ] || fail "Prometheus was restarted"

# nfsd threads live in the kernel: left running, they can keep the kind node from being killed
kubectl -n work delete pod app --wait=true >/dev/null
nfs rpc.nfsd 0 || true
echo "volume-stack gate passed"
