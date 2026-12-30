#!/usr/bin/env bash
# go2rtc gate, on the current kind cluster. Usage: gate-go2rtc.sh [chart folder]. Passes when:
#   - web page, API and RTSP ask for the generated password, and it is not in the log,
#   - a test picture from ffmpeg comes out as JPEG and RTSP, and reaches a second server in another Pod over WebRTC,
#   - the web page cannot allow another program than ffmpeg,
#   - streams added over the API survive a restart, an upgrade to a path and TLS, and an uninstall with a new install.
set -euo pipefail
chart="${1:-quench/go2rtc}"; n=rtest-go2rtc; W=http://localhost:18084; tmp="$(mktemp -d)"; pf=""; tls=(); round=0
fail() { echo "::error::$*"; kubectl get pods -o wide; kubectl logs "deployment/$n" --tail 40 || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
password() { kubectl get secret "$n" -o jsonpath='{.data.password}' | base64 -d; }
call() { curl -s "${tls[@]}" --max-time 30 -o "$tmp/r" -w '%{http_code}' "$@" || true; }
want() { local w="$1" c; shift; c="$(call "$@")"; [ "$c" = "$w" ] || fail "$c instead of $w for ${*: -1}: $(head -c 300 "$tmp/r")"; }
picture() { # picture <when> <stream>: a JPEG, also after a slow start of ffmpeg
  for _ in $(seq 20); do
    call "${me[@]}" "$W/api/frame.jpeg?src=$2" >/dev/null
    [ "$(head -c 2 "$tmp/r" | od -An -tx1 | tr -d ' ')" != ffd8 ] || return 0
    sleep 1
  done
  fail "no picture of $2 ($1)"
}
check() { # check <when>: one more stream, and every earlier one still gives a picture
  round=$((round + 1)); stop; kubectl rollout status "deployment/$n" --timeout=300s >/dev/null
  kubectl port-forward "svc/$n" 18084:1984 >/dev/null 2>&1 & pf=$!
  me=(-u "admin:$(password)")
  for _ in $(seq 60); do [ "$(call "${me[@]}" "$W/api")" = 200 ] && break; sleep 1; done
  want 200 "${me[@]}" "$W/api"
  for p in / /api /api/config "/api/frame.jpeg?src=test"; do want 401 "$W$p"; want 401 -u admin:guess "$W$p"; done
  want 200 "${me[@]}" -G -X PUT --data-urlencode "name=added$round" --data-urlencode 'src=ffmpeg:virtual?video&size=320x240&rate=5#video=h264' "$W/api/streams"
  picture "$1" test
  for i in $(seq "$round"); do picture "$1" "added$i"; done
  out="$(kubectl exec "deployment/$n" -- /usr/bin/ffprobe -v error -rtsp_transport tcp -show_entries stream=codec_name,width -of csv=p=0 "rtsp://admin:$(password)@$n:8554/test" 2>&1)" || fail "RTSP ($1): $out"
  [[ "$out" == *h264,640* ]] || fail "RTSP ($1): $out"
  out="$(kubectl exec "deployment/$n" -- /usr/bin/ffprobe -v error -rtsp_transport tcp "rtsp://$n:8554/test" 2>&1 || true)"
  [[ "$out" == *401* ]] || fail "RTSP without a password ($1): $out"
  echo "$1: $((round + 1)) streams"
}
install() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 8m >/dev/null || fail "install"; }

install
[ "$(kubectl get pod -l app.kubernetes.io/instance=rtest -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(password)"; [ "${#pw}" -ge 24 ] || fail "no generated password"
check "first start"

# a second go2rtc takes the stream over WebRTC and gives a picture of it
image="$(kubectl get deployment "$n" -o jsonpath='{.spec.template.spec.containers[0].image}')"
kubectl run peer --image="$image" --env="GO2RTC_PASSWORD=$pw" -- -config "streams.far=webrtc:http://admin:$pw@$n:1984/api/webrtc?src=test" >/dev/null
kubectl wait pod/peer --for=condition=Ready --timeout=60s >/dev/null || fail "the second server"
stop; kubectl port-forward pod/peer 18084:1984 >/dev/null 2>&1 & pf=$!
sleep 2; picture "over WebRTC" far; echo "WebRTC to another Pod: ok"
kubectl delete pod peer --wait >/dev/null
stop; kubectl port-forward "svc/$n" 18084:1984 >/dev/null 2>&1 & pf=$!
sleep 2; want 200 "${me[@]}" -X PATCH -H 'Content-Type: application/yaml' --data-binary $'exec: {allow_paths: [/usr/bin/go2rtc]}\nstreams: {run: "exec:/usr/bin/go2rtc -version"}\n' "$W/api/config"

if kubectl logs "deployment/$n" | grep -F "$pw" >/dev/null; then fail "the password is in the log"; fi
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
check "restart"
call "${me[@]}" "$W/api/frame.jpeg?src=run" >/dev/null
kubectl logs "deployment/$n" | grep -F "bin not in allow_paths" >/dev/null || fail "the web page allows another program"
echo "other programs: refused"
W="https://$n:18084/cams"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set config.api.base_path=/cams --wait --timeout 8m >/dev/null || fail "upgrade"
kubectl get secret "$n-tls" -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"; tls=(--cacert "$tmp/ca.crt" --resolve "$n:18084:127.0.0.1")
[ "$(password)" = "$pw" ] || fail "the upgrade made another password"
check "a path and TLS"
stop; helm uninstall rtest --wait >/dev/null
W=http://localhost:18084; tls=()
install
[ "$(password)" = "$pw" ] || fail "the new install made another password"
check "uninstall and new install"
echo "go2rtc gate passed"
