#!/usr/bin/env bash
# backup-health-stack gate, on the current kind cluster, with a real Velero, K8up and VolSync that store in SeaweedFS.
# CloudNativePG and Longhorn need more than kind has: their real resource types are filled with results by hand. Passes when:
#   - every image is a QuenchWorks build, and the stack may read the backup resources but not Secrets,
#   - a good plan of each tool raises no alert, and a failing one raises exactly BackupFailed,
#   - every dashboard query has data,
#   - storage that is gone and a plan that gets no good backup any more are noticed, and all ends after the repair.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/backup-health-stack
BB=ghcr.io/quenchworks/images/busybox@sha256:5c357f5a8445ac363c19e994059a1bc2b5a3c060ca3a37eda53a95ffd9eb295b
fail() { echo "::error::$1"; exit 1; }

echo "--- the backup tools"
for c in "$chart" quench/{backup-stack,k8up,snapshot-controller,volsync,cloudnative-pg,longhorn}; do helm dependency build "$c" >/dev/null; done
helm install backup quench/backup-stack --set seaweedfs.persistence.size=2Gi --wait --timeout 10m >/dev/null
helm install k8up quench/k8up --wait --timeout 10m >/dev/null
helm install snap quench/snapshot-controller -n kube-system --wait --timeout 5m >/dev/null   # VolSync exits without its CRDs
helm install volsync quench/volsync --wait --timeout 10m >/dev/null
kubectl annotate pvc --all k8up.io/backup=false >/dev/null   # not the backup store itself
crds() { python3 -c '
import sys,yaml
yaml.CSafeLoader.add_constructor("tag:yaml.org,2002:value",lambda l,n:n.value)
o=[d for d in yaml.load_all(sys.stdin,yaml.CSafeLoader) if d and d["kind"]=="CustomResourceDefinition"]
for d in o: d["spec"].pop("conversion",None)
print(yaml.dump_all(o,Dumper=yaml.CSafeDumper))'; }
for c in cloudnative-pg longhorn; do helm template x "quench/$c" --include-crds | crds | kubectl apply --server-side -f - >/dev/null; done
kubectl wait crd/{backups,scheduledbackups}.postgresql.cnpg.io crd/{volumes,backups,backuptargets}.longhorn.io --for=condition=Established --timeout=120s >/dev/null
for i in $(seq 60); do [ "$(kubectl get backupstoragelocations.velero.io default -o jsonpath='{.status.phase}')" = Available ] && break; [ "$i" -lt 60 ] || fail "Velero has no storage"; sleep 5; done

key() { kubectl get secret backup-s3 -o "jsonpath={.data.$1}" | base64 -d; }
ak="$(key AWS_ACCESS_KEY_ID)"; sk="$(key AWS_SECRET_ACCESS_KEY)"
kubectl create secret generic right --from-literal=password=gate-repository >/dev/null
kubectl create secret generic wrong --from-literal=password=not-the-password >/dev/null
for p in right wrong; do
  kubectl create secret generic "restic-$p" --from-literal=RESTIC_REPOSITORY=s3:http://backup-seaweedfs:8333/volsync --from-literal=RESTIC_PASSWORD="$(kubectl get secret "$p" -o jsonpath='{.data.password}' | base64 -d)" \
    --from-literal=AWS_ACCESS_KEY_ID="$ak" --from-literal=AWS_SECRET_ACCESS_KEY="$sk" >/dev/null
done
kubectl apply -f - >/dev/null <<Y
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: data }
spec: { accessModes: [ReadWriteOnce], resources: { requests: { storage: 64Mi } } }
---
apiVersion: v1
kind: Pod
metadata: { name: app }
spec:
  terminationGracePeriodSeconds: 1
  securityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 }
  containers: [{ name: app, image: "$BB", command: [sh, -c, "echo hello > /data/hello; sleep 36000"], volumeMounts: [{ name: d, mountPath: /data }] }]
  volumes: [{ name: d, persistentVolumeClaim: { claimName: data } }]
Y
kubectl wait pod/app --for=condition=Ready --timeout=180s >/dev/null

velero() { # name, storage location
  printf 'apiVersion: velero.io/v1\nkind: Schedule\nmetadata: { name: %s }\nspec: { schedule: "*/2 * * * *", template: { includedNamespaces: [default], includedResources: [configmaps], snapshotVolumes: false, storageLocation: %s } }\n' "$1" "$2" | kubectl apply -f - >/dev/null
}
k8up() { # name, Secret with the repository password
  printf 'apiVersion: k8up.io/v1\nkind: Schedule\nmetadata: { name: k8up-%s }\nspec:\n  backend: { repoPasswordSecretRef: { name: %s, key: password }, s3: { endpoint: "http://backup-seaweedfs:8333", bucket: k8up, accessKeyIDSecretRef: { name: backup-s3, key: AWS_ACCESS_KEY_ID }, secretAccessKeySecretRef: { name: backup-s3, key: AWS_SECRET_ACCESS_KEY } } }\n  backup: { schedule: "*/2 * * * *" }\n' "$1" "$2" | kubectl apply -f - >/dev/null
}
volsync() {
  printf 'apiVersion: volsync.backube/v1alpha1\nkind: ReplicationSource\nmetadata: { name: volsync-%s }\nspec: { sourcePVC: data, trigger: { schedule: "*/2 * * * *" }, restic: { repository: restic-%s, copyMethod: Direct, moverSecurityContext: { runAsUser: 1001, runAsGroup: 1001, fsGroup: 1001 } } }\n' "$1" "$2" | kubectl apply -f - >/dev/null
}
velero velero-good default; velero velero-bad no-such-storage
k8up good right; volsync good right
# the wrong password only fails once the right one has made the repository
for i in $(seq 90); do
  a="$(kubectl get backups.k8up.io -o jsonpath='{.items[*].status.conditions[?(@.type=="Completed")].reason}')"; b="$(kubectl get replicationsource volsync-good -o jsonpath='{.status.lastSyncTime}')"
  case "$a" in *Succeeded*) [ -z "$b" ] || break ;; esac
  [ "$i" -lt 90 ] || { kubectl get pods; kubectl get backups.k8up.io,replicationsources -o yaml | tail -80; fail "K8up or VolSync made no backup"; }; sleep 10
done
k8up bad wrong; volsync bad wrong

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
hand() { # resource, name, spec and labels (JSON), status (JSON)
  kubectl create -f - >/dev/null <<<"$3"; kubectl patch "$1" "$2" --subresource=status --type=merge -p "{\"status\":$4}" >/dev/null
}
for p in good bad; do
  printf 'apiVersion: postgresql.cnpg.io/v1\nkind: ScheduledBackup\nmetadata: { name: pg-%s }\nspec: { schedule: "0 0 1 * * *", cluster: { name: pg } }\n' "$p" | kubectl apply -f - >/dev/null
  st="{\"phase\":\"failed\"}"; [ "$p" = bad ] || st="{\"phase\":\"completed\",\"stoppedAt\":\"$now\"}"
  hand backups.postgresql.cnpg.io "pg-$p-1" "{\"apiVersion\":\"postgresql.cnpg.io/v1\",\"kind\":\"Backup\",\"metadata\":{\"name\":\"pg-$p-1\",\"labels\":{\"cnpg.io/scheduled-backup\":\"pg-$p\"}},\"spec\":{\"cluster\":{\"name\":\"pg\"}}}" "$st"
  last="$now"; [ "$p" = good ] || last=2026-01-01T00:00:00Z
  hand volumes.longhorn.io "vol-$p" "{\"apiVersion\":\"longhorn.io/v1beta2\",\"kind\":\"Volume\",\"metadata\":{\"name\":\"vol-$p\"},\"spec\":{}}" "{\"lastBackupAt\":\"$last\",\"kubernetesStatus\":{\"pvcName\":\"longhorn-$p\",\"namespace\":\"default\"}}"
done
hand backups.longhorn.io vol-bad-1 '{"apiVersion":"longhorn.io/v1beta2","kind":"Backup","metadata":{"name":"vol-bad-1"},"spec":{}}' '{"state":"Error","volumeName":"vol-bad"}'

echo "--- the stack"
cat > /tmp/limits.yaml <<'Y'
alerts:
  limits:
    - { namespace: default, plan: longhorn-bad, maxAgeHours: 100000 }
    - { namespace: default, plan: velero-good, maxAgeHours: 0.1 }
Y
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" -f /tmp/limits.yaml --wait --timeout 15m >/dev/null
imgs="$(kubectl get pods -l app.kubernetes.io/instance=rtest -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
can() { kubectl auth can-i "$@" -A --as system:serviceaccount:default:backup-health-reader 2>/dev/null || true; }
[ "$(can list backups.velero.io)$(can list schedules.k8up.io)$(can list replicationsources.volsync.backube)" = yesyesyes ] || fail "cannot read the backups"
[ "$(can list secrets)$(can list configmaps)$(can list pods)$(can delete backups.velero.io)" = nononono ] || fail "the stack may do more than read the backups"

kubectl port-forward svc/backup-health-alertmanager 19093:9093 >/dev/null 2>&1 & pf1=$!
kubectl port-forward svc/rtest-grafana 13000:"$(kubectl get svc rtest-grafana -o jsonpath='{.spec.ports[0].port}')" >/dev/null 2>&1 & pf2=$!
trap 'kill $pf1 $pf2 2>/dev/null || true' EXIT
pw="$(kubectl get secret rtest-grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
gf() { curl -fsS --retry 10 --retry-all-errors --retry-delay 2 -u "admin:$pw" "$@"; }
q() { gf -G --data-urlencode "query=$1" http://127.0.0.1:13000/api/datasources/proxy/uid/prometheus/api/v1/query; }
alerts() { curl -fsS --retry 5 --retry-all-errors --retry-delay 2 'http://127.0.0.1:19093/api/v2/alerts?active=true' | jq -r '.[].labels|.alertname+"/"+(.plan//.storage//"-")' | LC_ALL=C sort -u; }
want() { # seconds, expected lines
  local end=$((SECONDS+$1)) got="" exp; shift; exp="$(printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort -u)"
  while [ $SECONDS -lt $end ]; do
    got="$(alerts)"; [ "$got" = "$exp" ] && { echo "alerts: $(tr '\n' ' ' <<<"${got:-none}")"; return 0; }; sleep 5
  done
  echo "expected: $exp"; echo "got: $got"
  q '{__name__=~"backup:.*"}' | jq -r '.data.result[]|"\(.metric.__name__) \(.metric.tool) \(.metric.plan) \(.value[1])"' | sort
  kubectl get backups.velero.io,backups.k8up.io,replicationsources; return 1
}
# VolSync gives up after 8 tries, about 21 minutes, and the alert waits 5 more
want 2100 BackupFailed/{velero-bad,k8up-bad,volsync-bad,pg-bad,longhorn-bad} || fail "the wrong alerts are active"

n=0
while IFS= read -r e; do
  e="${e//\$tool/.*}"
  q "$e" > /tmp/q.json; [ "$(jq '.data.result|length' /tmp/q.json)" -gt 0 ] || fail "no data for the dashboard query: $e"
  n=$((n+1))
done < <(gf http://127.0.0.1:13000/api/dashboards/uid/backups | jq -r '.dashboard.panels[].targets[].expr')
[ "$n" = 9 ] || fail "$n dashboard queries, expected 9"
echo "$n dashboard queries have data"
q '(time() - backup:last_good) / 60' | jq -r '.data.result[]|"\(.metric.tool) \(.metric.plan): \(.value[1]) minutes old"'
[ "$(q 'count(backup:plan_created)' | jq -r '.data.result[0].value[1]')" = 10 ] || fail "expected ten plans"

echo "--- the storage is gone"
kubectl delete schedules.velero.io/velero-bad schedules.k8up.io/k8up-good schedules.k8up.io/k8up-bad replicationsource/volsync-good replicationsource/volsync-bad >/dev/null
kubectl delete backups.postgresql.cnpg.io/pg-bad-1 backups.longhorn.io/vol-bad-1 >/dev/null
kubectl scale statefulset backup-seaweedfs --replicas=0 >/dev/null
want 2400 BackupFailed/velero-good BackupTooOld/velero-good BackupStorageUnreachable/default || fail "the wrong alerts are active"

echo "--- the storage is back"
kubectl scale statefulset backup-seaweedfs --replicas=1 >/dev/null
want 1200 "" || fail "the alerts did not end"
if kubectl logs deploy/backup-health-reader | grep -i forbidden; then fail "kube-state-metrics asks for more than it may read"; fi
echo "backup-health-stack gate passed"
