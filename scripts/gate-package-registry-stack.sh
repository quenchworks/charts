#!/usr/bin/env bash
# package-registry-stack gate, on the current kind cluster, with the real clients. Passes when:
#   - every image is a QuenchWorks build,
#   - npm and Maven publish a package and install it again, pip installs an uploaded wheel, go downloads a module,
#   - publishing without the password is refused,
#   - all of it still works after every registry restarts.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/package-registry-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

w="$(mktemp -d "${GATE_TMP:-$HOME}/registry-gate.XXXXXX")"
pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true; chmod -R u+w "$w"; rm -r "$w"' EXIT
secret() { kubectl get secret "rtest-$1" -o jsonpath="{.data.$2}" | base64 -d; }
npm_pw="$(secret verdaccio admin-password)" py_pw="$(secret pypiserver admin-password)" mvn_pw="$(secret reposilite admin-secret)"
N=127.0.0.1:14873 G=127.0.0.1:13000 P=127.0.0.1:18081
forward() {
  [ ${#pfs[@]} = 0 ] || kill "${pfs[@]}" 2>/dev/null || true
  pfs=()
  kubectl port-forward svc/rtest-verdaccio 14873:4873 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/rtest-athens 13000:3000 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/rtest-pypiserver 18081:8080 >/dev/null 2>&1 & pfs+=($!)
  for u in "$N/-/ping" "$G/healthz" "$P/health"; do
    curl -fsS -o /dev/null --retry 60 --retry-all-errors --retry-delay 2 "http://$u" 2>/dev/null || fail "$u does not answer"
  done
}
forward

# npm: the package needs is-number, which Verdaccio gets from npmjs
mkdir "$w/npm-src"
echo '{"name":"quench-gate-pkg","version":"1.0.0","main":"i.js","dependencies":{"is-number":"7.0.0"}}' > "$w/npm-src/package.json"
echo 'module.exports = n => require("is-number")(n) ? "a number" : "not a number"' > "$w/npm-src/i.js"
npmc() { NPM_CONFIG_USERCONFIG="$w/$1" NPM_CONFIG_CACHE="$(mktemp -d "$w/npm.XXXX")" npm --registry "http://$N/" --no-audit --no-fund --no-update-notifier "${@:2}"; }
# what `npm login --auth-type=legacy` does, without its prompts: the password buys a token
npm_login() { curl -sS -u "admin:$1" -X PUT -H 'content-type: application/json' -d "{\"name\":\"admin\",\"password\":\"$1\"}" "http://$N/-/user/org.couchdb.user:admin" | jq -r '.token // empty'; }
[ -z "$(npm_login wrong)" ] || fail "Verdaccio gave a token for a wrong password"
token="$(npm_login "$npm_pw")"
[ -n "$token" ] || fail "Verdaccio refuses its generated password"
echo "//$N/:_authToken=$token" > "$w/npmrc"
echo "//$N/:_authToken=wrong" > "$w/npmrc-wrong"
if npmc npmrc-wrong publish "$w/npm-src" >"$w/out" 2>&1; then fail "npm published with a wrong token"; fi
grep -qE 'E40[13]' "$w/out" || fail "npm publish failed for another reason: $(tail -5 "$w/out")"
npmc npmrc publish "$w/npm-src"

# Python
(cd "$w" && python3 - <<'P'
import base64, hashlib, zipfile
d = "quench_gate-1.0.0.dist-info"
f = {"quench_gate.py": 'answer = "from pypiserver"\n',
     d + "/METADATA": "Metadata-Version: 2.1\nName: quench-gate\nVersion: 1.0.0\n",
     d + "/WHEEL": "Wheel-Version: 1.0\nGenerator: gate\nRoot-Is-Purelib: true\nTag: py3-none-any\n"}
h = lambda s: base64.urlsafe_b64encode(hashlib.sha256(s.encode()).digest()).rstrip(b"=").decode()
f[d + "/RECORD"] = "".join(f"{n},sha256={h(s)},{len(s)}\n" for n, s in f.items()) + d + "/RECORD,,\n"
with zipfile.ZipFile("quench_gate-1.0.0-py3-none-any.whl", "w") as z:
    for n, s in f.items(): z.writestr(n, s)
P
)
upload() { curl -sS -o /dev/null -w '%{http_code}' -u "admin:$1" -F ':action=file_upload' -F "content=@$w/quench_gate-1.0.0-py3-none-any.whl" "http://$P/"; }
case "$(upload wrong)" in 401|403) ;; *) fail "pypiserver took a wheel with a wrong password" ;; esac
[ "$(upload "$py_pw")" = 200 ] || fail "wheel upload refused"

# Maven, in a pod: it reaches Reposilite by its service name. Maven blocks plain HTTP in its global settings, so
# those are replaced by an empty file.
kubectl run mvn --image=maven:3.9-eclipse-temurin-21 --restart=Never --command -- sleep infinity
kubectl wait --for=condition=Ready pod/mvn --timeout=300s
settings() { echo "<settings><servers><server><id>gate</id><username>admin</username><password>$1</password></server></servers></settings>"; }
mkdir "$w/mvn"
settings "$mvn_pw" > "$w/mvn/settings.xml"; settings wrong > "$w/mvn/settings-wrong.xml"
echo "<settings/>" > "$w/mvn/global.xml"; echo "from reposilite" > "$w/mvn/gate.txt"
kubectl cp "$w/mvn" mvn:/w
M=http://rtest-reposilite:8080/releases
mvnc() { kubectl exec mvn -- mvn -B -q -gs /w/global.xml -s "/w/$1" "${@:2}"; }
deploy() { mvnc "$1" org.apache.maven.plugins:maven-deploy-plugin:3.1.4:deploy-file -DrepositoryId=gate -Durl="$M" -Dfile=/w/gate.txt -DgroupId=com.quenchworks -DartifactId=gate -Dversion=1.0.0 -Dpackaging=txt; }
if deploy settings-wrong.xml >"$w/out" 2>&1; then fail "Maven deployed with a wrong password"; fi
grep -qiE '401|403|unauthorized|forbidden' "$w/out" || fail "Maven deploy failed for another reason: $(grep -m2 ERROR "$w/out")"
deploy settings.xml

fetch() { # with empty client caches, so every byte comes from the registries
  local d; d="$(mktemp -d "$w/fetch.XXXX")"
  mkdir "$d/npm" && echo '{"private":true}' > "$d/npm/package.json"
  (cd "$d/npm" && npmc npmrc-none install quench-gate-pkg && [ "$(node -p 'require("quench-gate-pkg")(7)')" = "a number" ]) || fail "npm install"
  if grep '"resolved"' "$d/npm/package-lock.json" | grep -v "http://$N/"; then fail "npm went around Verdaccio"; fi
  GOPROXY="http://$G" GOMODCACHE="$d/go" GOFLAGS=-modcacherw GOTOOLCHAIN=local go mod download rsc.io/quote@v1.5.2 || fail "go mod download"
  grep -q 'func Hello' "$d/go/rsc.io/quote@v1.5.2/quote.go" || fail "the Go module is not complete"
  python3 -m pip install -q --no-cache-dir --disable-pip-version-check --index-url "http://$P/simple/" --target "$d/py" quench-gate || fail "pip install"
  [ "$(PYTHONPATH="$d/py" python3 -c 'import quench_gate; print(quench_gate.answer)')" = "from pypiserver" ] || fail "the wheel does not import"
  kubectl exec mvn -- rm -rf /root/.m2/repository/com/quenchworks
  mvnc settings.xml org.apache.maven.plugins:maven-dependency-plugin:3.8.1:get -Dartifact=com.quenchworks:gate:1.0.0:txt -DremoteRepositories="gate::default::$M" -Dtransitive=false || fail "mvn dependency:get"
  kubectl exec mvn -- cmp /w/gate.txt /root/.m2/repository/com/quenchworks/gate/1.0.0/gate-1.0.0.txt || fail "Maven got a different file"
}
fetch

kubectl rollout restart deployment -l app.kubernetes.io/instance=rtest
for a in verdaccio athens pypiserver reposilite; do kubectl rollout status "deployment/rtest-$a" --timeout=600s; done
kubectl exec deploy/rtest-athens -- find /var/lib/athens/storage -path '*rsc.io/quote*' -name '*.info' | grep . || fail "Athens lost its modules in a restart"
forward
fetch
echo "package-registry-stack: npm, go, pip and Maven work through their registry, also after a restart; wrong passwords refused: ok"
