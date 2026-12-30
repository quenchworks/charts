#!/usr/bin/env bash
# Install gate of the diun chart: a small registry whose tag changes, and which also receives the webhook. Pods in the
# namespace "watched" name its image; they never start, Diun reads only their definition. Usage: CHART_DIR=... gate-diun.sh
set -eo pipefail
kubectl create configmap gate --from-file=registry.js=/dev/stdin <<'EOF'
const {createHash} = require("node:crypto");
const sha = (s) => "sha256:" + createHash("sha256").update(s).digest("hex");
let n = 1;
const image = () => {
  const config = JSON.stringify({architecture: process.arch === "arm64" ? "arm64" : "amd64", os: "linux", created: "2026-01-0" + n + "T00:00:00Z", config: {Labels: {n: String(n)}}, rootfs: {type: "layers", diff_ids: []}});
  const manifest = JSON.stringify({schemaVersion: 2, mediaType: "application/vnd.oci.image.manifest.v1+json", config: {mediaType: "application/vnd.oci.image.config.v1+json", digest: sha(config), size: config.length}, layers: []});
  return {config, manifest};
};
require("node:http").createServer((q, r) => {
  const {config, manifest} = image(), u = q.url;
  if (u === "/hook") { let b = ""; q.on("data", (d) => b += d).on("end", () => { console.log("hook " + b.replace(/\s+/g, " ")); r.end(); }); return; }
  if (u === "/flip") { n++; r.end("ok"); return; }
  if (u === "/v2/") { r.end("{}"); return; }
  if (u.startsWith("/v2/team/app/tags/list")) { r.setHeader("content-type", "application/json"); r.end('{"name":"team/app","tags":["1.0"]}'); return; }
  if (u.startsWith("/v2/team/app/manifests/")) {
    r.writeHead(200, {"content-type": "application/vnd.oci.image.manifest.v1+json", "docker-content-digest": sha(manifest), "content-length": manifest.length});
    console.log("manifest " + u.split("/").pop() + " " + sha(manifest)); r.end(q.method === "HEAD" ? undefined : manifest); return;
  }
  if (u === "/v2/team/app/blobs/" + sha(config)) { r.end(config); return; }
  r.statusCode = 404; r.end("{}");
}).listen(5000, () => console.log("registry ready"));
EOF
kubectl create namespace watched
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: gate-registry, labels: { gate: registry } }
spec:
  volumes: [{ name: conf, configMap: { name: gate } }]
  containers:
    - name: registry
      image: ghcr.io/quenchworks/images/node:26.15.1
      command: [/usr/bin/node, /conf/registry.js]
      volumeMounts: [{ name: conf, mountPath: /conf }]
      readinessProbe: { httpGet: { path: /v2/, port: 5000 } }
---
apiVersion: v1
kind: Service
metadata: { name: gate-registry }
spec: { selector: { gate: registry }, ports: [{ port: 5000 }] }
---
apiVersion: v1
kind: Pod
metadata: { name: app, namespace: watched }
spec: { containers: [{ name: app, image: "gate-registry.default.svc:5000/team/app:1.0" }] }
---
# outside the namespaces that the chart may read
apiVersion: v1
kind: Pod
metadata: { name: other, namespace: default }
spec: { containers: [{ name: app, image: "gate-registry.default.svc:5000/team/app:2.0" }] }
EOF
kubectl wait pod/gate-registry --for=condition=Ready --timeout=180s
helm install rtest "$CHART_DIR" -f "$CHART_DIR/ci/default-values.yaml" --wait --timeout 8m

count() { kubectl logs gate-registry | grep -c "^$1" || true; }
fail() { echo "$1"; kubectl logs gate-registry --tail=20; kubectl logs deploy/rtest-diun --tail=40; exit 1; }
# waits until Diun has asked the registry n more times
checks() { local want=$(( $(count "manifest 1.0") + $1 )); for _ in $(seq 1 45); do [ "$(count "manifest 1.0")" -lt "$want" ] || return 0; sleep 2; done; fail "the registry was not asked"; }
flip() { kubectl exec gate-registry -- /usr/bin/node -e 'fetch("http://127.0.0.1:5000/flip")'; }
may() { kubectl auth can-i "$@" --as=system:serviceaccount:default:rtest-diun 2>/dev/null || true; }

checks 2
[ "$(count hook)" = 0 ] || fail "a message about an image that did not change"
flip
for _ in $(seq 1 30); do [ "$(count hook)" = 0 ] || break; sleep 2; done
[ "$(count hook)" = 1 ] || fail "no message about the new version"
kubectl logs gate-registry | grep '^hook' > /tmp/hook.txt
for want in '"status":"update"' '/team/app:1.0"' '"pod_namespace":"watched"'; do grep -qF "$want" /tmp/hook.txt || fail "the message lacks $want"; done
[ "$(count 'manifest 2.0')" = 0 ] || fail "Diun read a Pod outside its namespaces"
[ "$(may list pods -n watched)" = yes ] || fail "no right to read the Pods"
[ "$(may list pods -n default)" = no ] || fail "may read Pods in other namespaces"
[ "$(may get secrets -n watched)" = no ] || fail "may read Secrets"
kubectl get --raw /api/v1/namespaces/default/services/rtest-diun:9090/proxy/metrics > /tmp/metrics.txt
grep -q '^diun_' /tmp/metrics.txt || fail "no metrics"

# a new Pod keeps what was seen: nothing is reported twice
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait=true
kubectl rollout status deployment/rtest-diun --timeout=180s
checks 3
[ "$(count hook)" = 1 ] || fail "the same version was reported twice"
echo "diun: a changed tag is reported once, only the named namespace is read, no Secrets, the state survives: ok"
