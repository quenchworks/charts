#!/usr/bin/env bash
# batch-stack gate, on the current kind cluster. Two teams with 1 CPU each. Passes when:
#   - every image is a QuenchWorks build, and the setup Job makes both queues,
#   - a Job without any label goes through its team's queue, borrows what the other team leaves unused, and waits when
#     there is no room left; the lender gets its quota back at once,
#   - a Ray cluster and a training job wait and start in the same way,
#   - work in a namespace without a queue is left alone, and held after manageJobsWithoutQueueName,
#   - a new quota arrives with an upgrade, and running work keeps running.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/batch-stack
box=ghcr.io/quenchworks/images/busybox:1.38.0
fail() { echo "::error::$1"; kubectl get workloads,jobs,rayclusters,trainjobs,pods -A || true; kubectl -n batch logs deploy/kueue-controller-manager --tail=15 || true; exit 1; }
until_ok() { # <seconds> <message> <command...>
  local end=$((SECONDS + $1)) m="$2"; shift 2
  until "$@"; do [ $SECONDS -lt $end ] || fail "$m"; sleep 3; done
}
helm dependency build "$chart" >/dev/null
for n in batch red blue; do kubectl create namespace $n >/dev/null; done
up() { helm upgrade --install rtest "$chart" -n batch -f "$chart/ci/default-values.yaml" --wait --wait-for-jobs --timeout 5m "$@" >/dev/null || { kubectl -n batch describe pods | grep -A12 '^Events' || true; fail "helm upgrade"; }; }
up
imgs="$(kubectl -n batch get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 5 ] || fail "expected five images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi
for q in red blue; do kubectl wait --for=condition=Active clusterqueue/$q --timeout=60s >/dev/null || fail "queue $q is not active"; done

job() { # <namespace> <name> [cpu]
  kubectl create -f - >/dev/null <<J
apiVersion: batch/v1
kind: Job
metadata: { name: $2, namespace: $1 }
spec:
  template:
    spec:
      restartPolicy: Never
      terminationGracePeriodSeconds: 1
      containers: [{ name: main, image: $box, command: [sleep, "3600"], resources: { requests: { cpu: ${3:-800m}, memory: 32Mi } } }]
J
}
runs() { [ "$(kubectl -n "$1" get job "$2" -o jsonpath='{.status.ready}')" = 1 ]; }
held() { [ "$(kubectl -n "$1" get job "$2" -o jsonpath='{.spec.suspend}')" = true ]; }
running_red() { local n=0; for j in one two; do if runs red $j; then n=$((n + 1)); fi; done; [ "$n" = "$1" ]; }

until_ok 60 "Kueue refuses a Job" job red one
until_ok 120 "the first Job of red does not run" runs red one
job red two; until_ok 120 "red cannot borrow the quota that blue does not use" runs red two
job red three; sleep 10; held red three || fail "a third Job started without quota"
job blue own; until_ok 120 "blue does not get its quota back" runs blue own
until_ok 60 "red still runs both Jobs" running_red 1
job default free 100m; until_ok 60 "a Job without a queue does not run" runs default free
echo "Jobs wait, borrow and give back"

# from here on blue's quota is taken, and red has one Job running and two waiting: no room for anything
kubectl -n red delete job two three >/dev/null
until_ok 60 "red's first Job does not come back" runs red one
op="$(kubectl -n batch get deploy rtest-kuberay -o jsonpath='{.spec.template.spec.containers[0].image}')"
cat > /tmp/batch-gate.yaml <<Y
apiVersion: ray.io/v1
kind: RayCluster
metadata: { name: ray, namespace: blue }
spec:
  headGroupSpec:
    rayStartParams: {}
    template: # the operator's own image: this proves the queue, not Ray
      spec: { containers: [{ name: ray-head, image: "$op", command: ["/manager", "--help"], resources: { requests: { cpu: 500m, memory: 32Mi }, limits: { cpu: 500m, memory: 64Mi } } }] }
---
apiVersion: trainer.kubeflow.org/v1alpha1
kind: ClusterTrainingRuntime
metadata: { name: plain }
spec:
  mlPolicy: { numNodes: 2 }
  template:
    spec:
      replicatedJobs:
        - name: node
          template:
            metadata: { labels: { trainer.kubeflow.org/trainjob-ancestor-step: trainer } }
            spec:
              template:
                spec: { containers: [{ name: node, image: "$box", command: [sh, -c, "echo train-ok; sleep 2"], resources: { requests: { cpu: 300m, memory: 32Mi } } }] }
---
apiVersion: trainer.kubeflow.org/v1alpha1
kind: TrainJob
metadata: { name: train, namespace: blue }
spec: { runtimeRef: { name: plain } }
Y
until_ok 90 "the Ray cluster or the training job is refused" kubectl apply -f /tmp/batch-gate.yaml
waiting() { [ "$(kubectl -n blue get "$1" "$2" -o jsonpath='{.spec.suspend}')" = true ]; }
until_ok 30 "the Ray cluster does not wait" waiting raycluster ray
until_ok 30 "the training job does not wait" waiting trainjob train
sleep 10
[ "$(kubectl -n blue get pods -o name | wc -l)" = 1 ] || fail "a pod of waiting work exists"
kubectl -n blue delete job own >/dev/null
until_ok 120 "the Ray cluster does not start" sh -c '[ -n "$(kubectl -n blue get pods -l ray.io/cluster=ray -o name)" ]'
kubectl -n blue wait --for=condition=Complete trainjob/train --timeout=180s >/dev/null || fail "the training job does not finish"
echo "a Ray cluster and a training job wait and start"

pod="$(kubectl -n red get pods -l job-name=one -o jsonpath='{.items[0].metadata.uid}')"
kubectl create namespace green >/dev/null
job green old 100m; until_ok 60 "a Job in a namespace without a team does not run" runs green old
team=(--set 'teams[0].quota.cpu=3' --set 'teams[2].name=green,teams[2].namespace=green,teams[2].quota.cpu=1,teams[2].quota.memory=1Gi')
up "${team[@]}"
[ "$(kubectl get clusterqueue red -o jsonpath='{.spec.resourceGroups[0].flavors[0].resources[?(@.name=="cpu")].nominalQuota}')" = 3 ] || fail "the new quota did not arrive"
until_ok 60 "Kueue refuses a Job after the upgrade" job green new 100m
until_ok 60 "a Job of the new team does not run" runs green new
[ -n "$(kubectl -n green get workloads -o name | grep job-new)" ] || fail "a Job of the new team did not go through the queue"
sleep 10
runs green old || fail "adding a team stopped its running work"
runs default free || fail "the upgrade stopped a Job without a queue"
[ "$(kubectl -n red get pods -l job-name=one -o jsonpath='{.items[0].metadata.uid}')" = "$pod" ] || fail "the upgrade restarted running work"
for s in kueue-webhook-service kubeflow-trainer-controller-manager; do
  n="$(kubectl -n batch get endpointslices -l kubernetes.io/service-name=$s -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name}{"\n"}{end}' | sort -u | wc -l)"
  [ "$n" = 1 ] || fail "$s sends traffic to $n pods"
done

# a new Kueue setting starts a second Kueue pod (500m) before the first one stops; a CI runner has 4 CPUs
kubectl -n blue delete raycluster ray >/dev/null
kubectl -n green delete job old new >/dev/null
up "${team[@]}" --set kueue.config.manageJobsWithoutQueueName=true
until_ok 60 "Kueue refuses a Job after the second upgrade" job default late 100m
sleep 10; held default late || fail "manageJobsWithoutQueueName has no effect"
until_ok 60 "a running Job without a queue keeps running, the README says that Kueue stops it" held default free
[ "$(kubectl -n red get pods -l job-name=one -o jsonpath='{.items[0].metadata.uid}')" = "$pod" ] || fail "the setting restarted work that has a queue"
echo "batch-stack: queues, borrowing, Ray and training jobs, upgrade: ok"
