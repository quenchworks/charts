#!/usr/bin/env bash
# glpi gate, on the current kind cluster. Usage: gate-glpi.sh [chart folder]. Passes when:
#   - there is no web installer, a visitor gets nothing, GLPI's public passwords are refused and the generated one is not,
#   - a computer and a document come back after the install, a restart with MariaDB, an upgrade to an own address with TLS
#     and a trusted proxy, and an uninstall with a new install,
#   - a scheduled job has run.
set -euo pipefail
chart="${1:-quench/glpi}"; W=http://localhost:18080; tmp="$(mktemp -d)"; pf=""; tls=()
fail() { echo "::error::$*"; kubectl logs deployment/rtest-glpi --tail=40 2>/dev/null || true; exit 1; }
stop() { [ -z "$pf" ] || { kill "$pf" 2>/dev/null || true; wait "$pf" 2>/dev/null || true; }; pf=""; }
trap 'stop; rm -rf "$tmp"' EXIT
up() {
  stop; kubectl rollout status deployment/rtest-glpi --timeout=420s >/dev/null
  kubectl port-forward svc/rtest-glpi 18080:8080 >/dev/null 2>&1 & pf=$!
  curl -fsS "${tls[@]}" -o /dev/null --retry 30 --retry-delay 1 --retry-all-errors "$W/" 2>/dev/null || fail "no answer"
}
# req <path> [curl args]: prints the status, body in $tmp/r
req() { local p="$1"; shift; curl -s "${tls[@]}" -b "$tmp/jar" -c "$tmp/jar" -H "X-Forwarded-For: 203.0.113.7" -o "$tmp/r" -w '%{http_code}' "$@" "$W$p"; }
# login <user> <password>: the status of the first page after it
login() {
  rm -f "$tmp/jar"; req / >/dev/null
  req /front/login.php --data-urlencode "login_name=$1" --data-urlencode "login_password=$2" >/dev/null; req /front/central.php
}
form() { local c; c="$(req "$@")"; [ "$c" = 302 ] || fail "$1: $c $(head -c 400 "$tmp/r")"; }
log() { kubectl exec deployment/rtest-glpi -c glpi -- cat "/var/lib/glpi/files/_log/$1.log" 2>/dev/null || true; }
kept() {
  local c; c="$(login glpi "$pw")"; [ "$c" = 200 ] || fail "the admin does not get in $1: $c"
  c="$(req '/ajax/common.tabs.php?_target=/front/computer.form.php&_itemtype=Computer&_glpi_tab=Computer%24main&id=1')"
  [ "$c" = 200 ] && grep -F 'value="SN-4711"' "$tmp/r" >/dev/null || fail "the computer $1: $c"
  c="$(req '/front/document.send.php?docid=1')"; [ "$c" = 200 ] && [ "$(cat "$tmp/r")" = "gate manual" ] || fail "the document $1: $c"
  echo "$1: ok"
}
inst() { helm install rtest "$chart" -f "$chart/ci/default-values.yaml" "$@" --wait --timeout 10m >/dev/null; up; }

inst
[ "$(kubectl get pod -l app.kubernetes.io/name=glpi -o jsonpath='{.items[0].spec.securityContext.runAsUser}')" = 1001 ] || fail "not uid 1001"
pw="$(kubectl get secret rtest-glpi -o jsonpath='{.data.admin-password}' | base64 -d)"; [ ${#pw} -ge 24 ] || fail "no generated password"
[ "$(req /install/install.php)" = 404 ] || fail "a web installer answers"
for p in glpi:glpi tech:tech normal:normal post-only:postonly; do
  c="$(login "${p%:*}" "${p#*:}")"; [ "$c" != 200 ] || fail "the public password of ${p%:*} opens the account"
done
[ "$(login glpi "$pw")" = 200 ] || fail "the generated password does not open the admin's account"
form /front/computer.form.php -d 'add=1&name=Gate-PC&serial=SN-4711&entities_id=0'
kubectl exec deployment/rtest-glpi -c glpi -- sh -c 'printf "gate manual" > /var/lib/glpi/files/_tmp/manual.txt'
form /front/document.form.php -d 'add=1&name=Manual&entities_id=0' --data-urlencode '_filename[0]=manual.txt' --data-urlencode '_prefix_filename[0]='
kept "sign-in, a computer and a document"
rm -f "$tmp/jar"; c="$(req '/front/document.send.php?docid=1')"; [ "$c" != 200 ] || fail "a visitor reads the document"
case "$(log event)" in *203.0.113.7*) fail "a visitor chose the own address in the log" ;; esac
n=0; for _ in $(seq 60); do case "$(log cron)" in *"External #1: Launch"*) n=1; break ;; esac; sleep 3; done
[ "$n" = 1 ] || fail "no scheduled job has run"
[ "$(kubectl get pod -l app.kubernetes.io/name=glpi -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}')" = 0 ] || fail "the pod restarted"
echo "scheduled jobs: ok"
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null; up; kept "restart with MariaDB"
helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --set tls.enabled=true --set siteUrl=https://rtest-glpi:18080 --set 'trustedProxies={0.0.0.0/0}' --wait --timeout 10m >/dev/null
kubectl get secret rtest-glpi-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$tmp/ca.crt"
W=https://rtest-glpi:18080; tls=(--cacert "$tmp/ca.crt" --resolve rtest-glpi:18080:127.0.0.1); up; kept "own address with TLS"
case "$(log event)" in *"glpi log in from IP 203.0.113.7"*) ;; *) fail "the address from a trusted proxy is not in the log: $(log event | tail -4)" ;; esac
if curl -fsS -o /dev/null http://localhost:18080/ 2>/dev/null; then fail "plain HTTP still answers with tls.enabled"; fi
stop; helm uninstall rtest --wait >/dev/null
W=http://localhost:18080; tls=(); inst
[ "$(kubectl get secret rtest-glpi -o jsonpath='{.data.admin-password}' | base64 -d)" = "$pw" ] || fail "a new password after the new install"
kept "uninstall and a new install"
echo "glpi gate passed"
