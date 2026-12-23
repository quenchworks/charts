#!/usr/bin/env bash
# image-build-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - a pod in the namespace builds the README's example and pushes it, and the image can be read back without a password,
#   - a push without a password, or with a wrong one, is refused,
#   - a new BuildKit pod with an empty disk takes the steps from the cache in the registry, and without it runs them again,
#   - a pod in another namespace cannot use the build daemon,
#   - images survive a new registry pod, and an image that lost its tag is deleted while the tagged one stays.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/image-build-stack
w="$(mktemp -d)"; pf=""
trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true; rm -r "$w"' EXIT
fail() { echo "::error::$1"; tail -20 "$w/out" 2>/dev/null || true; kubectl logs statefulset/rtest-zot --tail=10 || true; kubectl logs deploy/rtest-buildkit --tail=10 || true; exit 1; }
pass="gate-$(openssl rand -hex 8)" R=rtest-zot:5000
helm dependency build "$chart" >/dev/null

kubectl run hash --restart=Never --image=ghcr.io/quenchworks/images/httpd:2.4.72 --command -- htpasswd -nbB ci "$pass" >/dev/null
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/hash --timeout=180s >/dev/null
kubectl logs hash | grep '^ci:' > "$w/htpasswd" || fail "no password hash"
kubectl delete pod hash >/dev/null
kubectl create secret generic image-build-registry --from-file=htpasswd="$w/htpasswd" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m >/dev/null

imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

# the client: buildctl from the BuildKit image, and the README's two files
bk="$(grep buildkit <<<"$imgs")"
for d in good wrong; do
  p="$pass"; [ $d = good ] || p=wrong
  mkdir "$w/$d"; printf '{"auths":{"%s":{"auth":"%s"}}}' "$R" "$(printf 'ci:%s' "$p" | base64 -w0)" > "$w/$d/config.json"
  kubectl create secret generic "docker-$d" --from-file="$w/$d/config.json" >/dev/null
done
mkdir "$w/none"; echo '{}' > "$w/none/config.json"; kubectl create secret generic docker-none --from-file="$w/none/config.json" >/dev/null
printf 'FROM ghcr.io/quenchworks/images/busybox:1.38.0\nARG MARK=one\nRUN date +%%s%%N > /tmp/stamp && echo $MARK >> /tmp/stamp\n' > "$w/Dockerfile"
kubectl create configmap context --from-file="$w/Dockerfile" >/dev/null
kubectl create namespace other >/dev/null
client() { # <namespace>
  local v='' m='' d
  if [ "$1" = default ]; then
    for d in good wrong none; do v="$v,{\"name\":\"$d\",\"secret\":{\"secretName\":\"docker-$d\"}}"; m="$m,{\"name\":\"$d\",\"mountPath\":\"/auth/$d\"}"; done
    v="$v,{\"name\":\"src\",\"configMap\":{\"name\":\"context\"}}"; m="$m,{\"name\":\"src\",\"mountPath\":\"/src\"}"
  fi
  kubectl -n "$1" apply -f - >/dev/null <<J
{"apiVersion":"v1","kind":"Pod","metadata":{"name":"client"},"spec":{"containers":[{"name":"c","image":"$bk","command":["/bin/sleep","3600"],
"volumeMounts":[{"name":"tmp","mountPath":"/tmp"}$m]}],"volumes":[{"name":"tmp","emptyDir":{}}$v]}}
J
  kubectl -n "$1" wait --for=condition=ready pod/client --timeout=120s >/dev/null
}
client default; client other
build() { # <account> <tag> <more buildctl arguments>
  kubectl exec client -- env DOCKER_CONFIG="/auth/$1" timeout 300 buildctl --addr tcp://rtest-buildkit:1234 build \
    --frontend dockerfile.v0 --local context=/src --local dockerfile=/src \
    --output "type=image,name=$R/app:$2,push=true" "${@:3}" > "$w/out" 2>&1
}
forward() {
  [ -z "$pf" ] || { kill "$pf" 2>/dev/null; wait "$pf" 2>/dev/null; } || true
  kubectl rollout status statefulset/rtest-zot --timeout=180s >/dev/null
  kubectl port-forward svc/rtest-zot 15000:5000 >/dev/null 2>&1 & pf=$!
  for _ in $(seq 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:15000/v2/app/tags/list || true)" != 000 ] && return; sleep 2; done
  fail "registry not reachable"
}
A='Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'
code() { curl -s -o /dev/null -w '%{http_code}' -H "$A" "http://127.0.0.1:15000/v2/app/manifests/$1"; }
digest() { curl -fsSI -H "$A" "http://127.0.0.1:15000/v2/app/manifests/$1" | tr -d '\r' | awk 'tolower($1)=="docker-content-digest:"{print $2}'; }
last() { # the digest of the RUN step's layer
  local m; m="$(curl -fsS -H "$A" "http://127.0.0.1:15000/v2/app/manifests/$1")"
  python3 -c 'import json,sys,urllib.request as u
m=json.loads(sys.argv[1])
if "manifests" in m:
  d=next(x["digest"] for x in m["manifests"] if x["platform"]["architecture"]!="unknown")
  m=json.load(u.urlopen(u.Request("http://127.0.0.1:15000/v2/app/manifests/"+d,headers={"Accept":"application/vnd.oci.image.manifest.v1+json"})))
print(m["layers"][-1]["digest"])' "$m"
}

for a in none wrong; do
  if build "$a" refused; then fail "a push with $a password went through"; fi
  grep -qiE '401|unauthorized|authentication required|denied' "$w/out" || fail "the push with $a password failed for another reason"
done
cache=(--import-cache "type=registry,ref=$R/app:cache")
build good 1 --export-cache "type=registry,ref=$R/app:cache,mode=max" || fail "build and push"
forward
[ "$(code 1)" = 200 ] || fail "app:1 is not in the registry"
[ "$(code refused)" = 404 ] || fail "a refused push is in the registry"
echo "build and push: only with the password, and everyone in reach can pull"

if kubectl -n other exec client -- timeout 15 buildctl --addr tcp://rtest-buildkit.default.svc:1234 debug workers > "$w/out" 2>&1; then fail "another namespace can use the build daemon"; fi
kubectl exec client -- timeout 15 buildctl --addr tcp://rtest-buildkit:1234 debug workers > "$w/out" 2>&1 || fail "the namespace itself cannot"
echo "build daemon: closed to other namespaces"

fresh() { kubectl delete pod -l app.kubernetes.io/name=buildkit --wait >/dev/null; kubectl rollout status deployment/rtest-buildkit --timeout=180s >/dev/null; }
fresh; build good 2 "${cache[@]}" || fail "build with the cache"
[ "$(last 1)" = "$(last 2)" ] || fail "a new BuildKit pod did not use the cache in the registry"
fresh; build good 3 || fail "build without the cache"
[ "$(last 1)" != "$(last 3)" ] || fail "the step gives the same layer without a cache, so the test proves nothing"
echo "cache: a new BuildKit pod takes the steps from the registry"

old="$(digest 3)"
build good 3 --opt build-arg:MARK=two || fail "second push of app:3"
[ "$(digest 3)" != "$old" ] || fail "app:3 did not change"
python3 - "$chart/values.yaml" > "$w/config.json" <<'P'
import re, sys, textwrap
t = open(sys.argv[1]).read()
c = textwrap.dedent(t.split("configJson: |\n", 1)[1])
for a, b in (('"gcDelay": "2h"', '"gcDelay": "1s"'), ('"gcInterval": "24h"', '"gcInterval": "10s"'), ('"delay": "24h"', '"delay": "1s"')):
    assert c.count(a) == 1, a
    c = c.replace(a, b)
print(c)
P
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set-file zot.config.configJson="$w/config.json" --wait --timeout 5m >/dev/null
forward
for _ in $(seq 40); do gone="$(code "$old")"; [ "$gone" = 404 ] && break; sleep 5; done
[ "$gone" = 404 ] || fail "the image without a tag is still there: $gone"
for t in 1 2 3 cache; do [ "$(code $t)" = 200 ] || fail "app:$t is gone after the cleanup and a new registry pod"; done
echo "image-build-stack: push with a password, cache in the registry, closed to other namespaces, cleanup: ok"
