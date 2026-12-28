#!/usr/bin/env bash
# zammad gate for admin, settings and caCertificates, on the current kind cluster. More arguments go to every helm command.
# Passes when:
#   - the first admin exists before the web page does, signs in with the generated password, and the wizard is closed,
#   - the settings are set (templates included), and a change arrives with the upgrade; the admin and password stay,
#   - Zammad trusts a server with a certificate from the given CA (the API server of the cluster), and not without it,
#   - a setting that Zammad does not have stops the start with its name in the log.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/zammad; more=("$@"); r=zset
fail() { echo "::error::$1"; kubectl get pods; kubectl logs deploy/$r-zammad -c setup --tail 20 || true; kubectl logs deploy/$r-zammad -c railsserver --tail 20 | cut -c1-300 || true; exit 1; }
tmp="$(mktemp -d)"; B=http://127.0.0.1:18081; pf=""
trap 'kill $pf 2>/dev/null || true' EXIT
helm dependency build "$chart" >/dev/null 2>&1 || helm dependency update "$chart" >/dev/null
kubectl get configmap kube-root-ca.crt -o jsonpath='{.data.ca\.crt}' > "$tmp/ca.crt"
kubectl create secret generic company-ca --from-file=ca.crt="$tmp/ca.crt" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
cat > "$tmp/v.yaml" <<'V'
admin: { email: first@example.com }
settings: { product_name: "Desk of {{ .Release.Name }}", fqdn: help.example.com, http_type: http }
caCertificates: { existingSecret: company-ca }
V
flags=(-f "$chart/ci/default-values.yaml" -f "$tmp/v.yaml" "${more[@]}")
open_port() { kill $pf 2>/dev/null || true; kubectl port-forward svc/$r-zammad 18081:8080 >/dev/null 2>&1 & pf=$!; for _ in $(seq 40); do curl -fsS -m 5 -o /dev/null "$B/" 2>/dev/null && return 0; sleep 2; done; fail "Zammad does not answer"; }
rails() { kubectl exec deploy/$r-zammad -c railsserver -- "${@:2}" bundle exec rails r "$1" 2>/dev/null | tail -1; }
helm install $r "$chart" "${flags[@]}" --wait --timeout 20m >/dev/null || fail "the install failed"
open_port
kubectl logs deploy/$r-zammad -c setup | grep "created the admin first@example.com" >/dev/null || fail "the setup did not make the admin"
pw="$(kubectl get secret $r-zammad-setup -o jsonpath='{.data.admin-password}' | base64 -d)"
me() { curl -fsS -m 60 -u "first@example.com:$pw" "$B/api/v1/users/me" | jq -r .email; }
[ "$(me)" = first@example.com ] || fail "the first admin cannot sign in"
[ "$(curl -fsS -m 30 -u "first@example.com:$pw" "$B/api/v1/getting_started" | jq -r .setup_done)" = true ] || fail "the setup is not marked as done"
for p in getting_started getting_started/auto_wizard; do [ "$(curl -s -m 30 -o /dev/null -w '%{http_code}' "$B/api/v1/$p")" = 403 ] || fail "a stranger can still open the setup wizard ($p)"; done
[ "$(rails 'print Setting.get("product_name")')" = "Desk of $r" ] || fail "product_name is not set"
echo "admin, password and settings: ok"
probe='begin; print Net::HTTP.get_response(URI("https://kubernetes.default.svc/version")).code; rescue OpenSSL::SSL::SSLError; print "untrusted"; end'
[ "$(rails "$probe")" != untrusted ] || fail "the given CA is not trusted"
[ "$(rails "$probe" env SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt)" = untrusted ] || fail "the CA test proves nothing: the server is trusted without it"
echo "own certificate authority: ok"
helm upgrade $r "$chart" "${flags[@]}" --set settings.product_name=Renamed --wait --timeout 20m >/dev/null || fail "the upgrade failed"
open_port
[ "$(rails 'print Setting.get("product_name")')" = Renamed ] || fail "the changed setting did not arrive"
[ "$(kubectl get secret $r-zammad-setup -o jsonpath='{.data.admin-password}' | base64 -d)" = "$pw" ] && [ "$(me)" = first@example.com ] || fail "the admin or the password changed on upgrade"
[ "$(rails 'print User.where(email: "first@example.com").count')" = 1 ] || fail "the admin exists twice"
echo "upgrade: ok"
helm upgrade $r "$chart" "${flags[@]}" --set settings.no_such_setting=1 >/dev/null
for _ in $(seq 60); do kubectl logs deploy/$r-zammad -c setup 2>/dev/null | grep "no setting named no_such_setting" >/dev/null && { echo "zammad setup gate passed"; exit 0; }; sleep 5; done
fail "an unknown setting did not stop the start"
