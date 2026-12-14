#!/usr/bin/env bash
# autoscaling-stack install gate. Installs the umbrella as one release into the current kind cluster
# and passes only when:
#   - every image is a QuenchWorks build,
#   - metrics-server serves the metrics API (kubectl top),
#   - a KEDA cpu ScaledObject, reading that API, scales a busy Deployment above one replica,
#   - the VPA recommender, reading the same API, writes a recommendation for it,
#   - the descheduler runs its loop without RBAC errors.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
ns=autoscaling rel=as
busybox=ghcr.io/quenchworks/images/busybox:1.38.0

helm dependency build quench/autoscaling-stack >/dev/null
# kind's kubelets serve certificates the cluster CA never signed (see the metrics-server chart)
helm install "$rel" quench/autoscaling-stack -n "$ns" --create-namespace \
  --set metrics-server.kubelet.insecureTLS=true --wait --timeout 10m

imgs="$(kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{range .spec.initContainers[*]}{.image}{"\n"}{end}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*\(:[0-9.]*\)\?@sha256:' <<<"$imgs"; then echo "image not from QuenchWorks"; exit 1; fi

# 1. the metrics API answers
ok=""
for _ in $(seq 1 40); do kubectl top nodes >/tmp/top.txt 2>&1 && { ok=1; break; }; sleep 5; done
[ -n "$ok" ] || { echo "metrics API never answered:"; cat /tmp/top.txt; exit 1; }
cat /tmp/top.txt

# a Deployment that burns a full core against a 50m request, scaled by KEDA on cpu and watched by VPA
kubectl create namespace app
kubectl apply -f - <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: { name: busy, namespace: app }
spec:
  replicas: 1
  selector: { matchLabels: { app: busy } }
  template:
    metadata: { labels: { app: busy } }
    spec:
      containers:
        - name: busy
          image: ${busybox}
          command: [busybox, sh, -c, "while :; do :; done"]
          resources: { requests: { cpu: 50m, memory: 16Mi }, limits: { cpu: 500m, memory: 32Mi } }
---
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata: { name: busy, namespace: app }
spec:
  scaleTargetRef: { name: busy }
  minReplicaCount: 1
  maxReplicaCount: 3
  pollingInterval: 15
  triggers:
    - type: cpu
      metricType: Utilization
      metadata: { value: "50" }
---
apiVersion: autoscaling.k8s.io/v1
kind: VerticalPodAutoscaler
metadata: { name: busy, namespace: app }
spec:
  targetRef: { apiVersion: apps/v1, kind: Deployment, name: busy }
  updatePolicy: { updateMode: "Off" }
EOF

# 2. KEDA made an HPA and it scaled up
for _ in $(seq 1 30); do kubectl -n app get hpa keda-hpa-busy >/dev/null 2>&1 && break; sleep 4; done
kubectl -n app get hpa keda-hpa-busy
reps=1
for _ in $(seq 1 60); do
  reps="$(kubectl -n app get deploy busy -o jsonpath='{.spec.replicas}')"
  [ "${reps:-1}" -gt 1 ] && break; sleep 5
done
[ "${reps:-1}" -gt 1 ] || { echo "KEDA never scaled busy above 1"; kubectl -n app describe hpa keda-hpa-busy | tail -20; exit 1; }
echo "KEDA scaled busy to $reps replicas on cpu"

# 3. the VPA recommender wrote a recommendation
rec=""
for _ in $(seq 1 60); do
  rec="$(kubectl -n app get vpa busy -o jsonpath='{.status.recommendation.containerRecommendations[0].target}')"
  [ -n "$rec" ] && break; sleep 6
done
[ -n "$rec" ] || { echo "VPA wrote no recommendation"; kubectl -n app describe vpa busy | tail -20; exit 1; }
echo "VPA recommends $rec"

# 4. the descheduler loop runs with its RBAC
dl="$(kubectl -n "$ns" logs deploy/"$rel"-descheduler --tail=300)"
if grep -Eiq 'forbidden|cannot list|cannot get' <<<"$dl"; then echo "descheduler RBAC errors:"; grep -Ei 'forbidden|cannot' <<<"$dl" | head; exit 1; fi
grep -Eiq 'descheduler|evict|strateg|plugin' <<<"$dl" || { echo "descheduler logged nothing recognisable"; tail -20 <<<"$dl"; exit 1; }

echo "autoscaling-stack: metrics API up, KEDA scaled on cpu to $reps, VPA recommended, descheduler ran: ok"
