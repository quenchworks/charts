#!/usr/bin/env bash
# reading-stack gate, on the current kind cluster. Passes when:
#   - every image is a QuenchWorks build,
#   - Miniflux subscribes to a feed that RSS-Bridge makes, and is refused without the password,
#   - an entry saved in Miniflux arrives in Readeck,
#   - the feed still updates, and entry and article are kept, after every pod restarts.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/reading-stack
fail() { echo "::error::$1"; exit 1; }

helm dependency build "$chart" >/dev/null
helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 15m
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
[ "$(wc -l <<<"$imgs")" = 4 ] || fail "expected four images"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

w="$(mktemp -d)"; pfs=()
trap 'kill "${pfs[@]}" 2>/dev/null || true; rm -r "$w"' EXIT
secret() { kubectl get secret "rtest-$1" -o jsonpath="{.data.$2}" | base64 -d; }
mini_pw="$(secret miniflux admin-password)" bridge_pw="$(secret rss-bridge password)" deck_pw="$(secret readeck password)"
F=http://127.0.0.1:18080 R=http://127.0.0.1:18000
forward() {
  [ ${#pfs[@]} = 0 ] || kill "${pfs[@]}" 2>/dev/null || true
  pfs=()
  kubectl port-forward svc/rtest-miniflux 18080:80 >/dev/null 2>&1 & pfs+=($!)
  kubectl port-forward svc/rtest-readeck 18000:8000 >/dev/null 2>&1 & pfs+=($!)
  for u in "$F/healthcheck" "$R/login"; do
    curl -fsS -o /dev/null --retry 60 --retry-all-errors --retry-delay 2 "$u" 2>/dev/null || fail "$u does not answer"
  done
}
forward
mini() { curl -sS -H "Content-Type: application/json" -u "admin:$mini_pw" -X "$1" "$F/v1/$2" "${@:3}"; } # <method> <path> [curl options]

feed='http://rtest-rss-bridge:8080/?action=display&bridge=DemoBridge&context=testCheckbox&format=Atom'
out="$(mini POST feeds -d "$(jq -n --arg u "$feed" '{feed_url:$u}')")"
grep -q 401 <<<"$out" || fail "RSS-Bridge did not ask for a password: $out"
out="$(mini POST feeds -d "$(jq -n --arg u "$feed" --arg p "$bridge_pw" '{feed_url:$u,username:"admin",password:$p}')")"
id="$(jq -r '.feed_id // empty' <<<"$out")"
[ -n "$id" ] || fail "Miniflux cannot subscribe to RSS-Bridge: $out"
entry="$(mini GET "feeds/$id/entries" | jq -r '.entries[] | select(.title == "Test") | .id')"
[ -n "$entry" ] || fail "no entry in the feed"

# a token, made in Readeck's own page
deck() { curl -sS -b "$w/deck" -c "$w/deck" "$@"; }
deck -o /dev/null --data-urlencode username=admin --data-urlencode "password=$deck_pw" "$R/login"
page="$(deck -o /dev/null -w '%{redirect_url}' -X POST "$R/profile/tokens")"
[ -n "$page" ] || fail "Readeck made no token"
token="$(deck "$page" | sed -n 's/.*value="Authorization: Bearer \([A-Za-z0-9]*\)".*/\1/p')"
[ -n "$token" ] || fail "no token on $page"
articles() { curl -sS -H "Authorization: Bearer $token" "$R/api/bookmarks" | jq '[.[] | select(.url == "http://example.com/test")] | length'; }
[ "$(articles)" = 0 ] || fail "the article is in Readeck too early"

# the token goes into Miniflux's settings page
flux() { curl -sS -b "$w/flux" -c "$w/flux" "$@"; }
csrf() { sed -n 's/.*name="csrf" value="\([^"]*\)".*/\1/p' | head -n 1; }
flux --data-urlencode "csrf=$(flux "$F/" | csrf)" --data-urlencode username=admin --data-urlencode "password=$mini_pw" -o /dev/null "$F/login"
flux --data-urlencode "csrf=$(flux "$F/integrations" | csrf)" -d readeck_enabled=1 --data-urlencode readeck_url=http://rtest-readeck:8000 --data-urlencode "readeck_api_key=$token" -o /dev/null "$F/integration"
out="$(mini POST "entries/$entry/save" -w '%{http_code}')"
[ "$out" = 202 ] || fail "Miniflux refuses to save: $out"
for _ in $(seq 30); do [ "$(articles)" = 1 ] && break; sleep 2; done
[ "$(articles)" = 1 ] || { kubectl logs deploy/rtest-miniflux --tail=20; fail "the saved entry did not reach Readeck"; }

kubectl delete pod -l app.kubernetes.io/instance=rtest --wait
kubectl rollout status statefulset/rtest-postgresql --timeout=300s
for a in miniflux rss-bridge readeck; do kubectl rollout status "deployment/rtest-$a" --timeout=300s; done
forward
[ "$(mini GET "entries/$entry" | jq -r .title)" = Test ] || fail "Miniflux lost the entry"
[ "$(articles)" = 1 ] || fail "Readeck lost the article"
out="$(mini PUT "feeds/$id/refresh" -w '%{http_code}')"
[ "$out" = 204 ] || fail "the feed does not refresh: $out"
[ "$(mini GET "feeds/$id" | jq '.parsing_error_count')" = 0 ] || fail "the feed does not update after a restart"
echo "reading-stack: Miniflux reads a feed from RSS-Bridge and saves an entry to Readeck, both kept over a restart; no feed without the password: ok"
