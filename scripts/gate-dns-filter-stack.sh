#!/usr/bin/env bash
# dns-filter-stack gate, on the current kind cluster with internet access. Passes when:
#   - every image is a QuenchWorks build,
#   - names resolve and names on the real block list get 0.0.0.0, over TCP and, from a pod, over UDP,
#   - a signed zone resolves and a broken signature is refused; a name only Unbound knows comes through Blocky,
#   - no lookup is in Blocky's log, not even one that failed,
#   - the README's example answers its own name and unblocks one name, and the rest stays blocked,
#   - without Unbound a new name fails (no public fallback) and blocking goes on,
#   - it works again after new pods.
set -euo pipefail
ctx="$(kubectl config current-context)"
case "$ctx" in kind-*) ;; *) echo "refusing to run against context $ctx"; exit 1 ;; esac
chart=quench/dns-filter-stack
fail() { echo "::error::$1"; kubectl logs -l app.kubernetes.io/name=blocky --tail=20 || true; exit 1; }
w="$(mktemp -d)"; pf=""
trap '[ -z "$pf" ] || kill "$pf" 2>/dev/null || true; rm -r "$w"' EXIT

if [ -z "${SKIP_INSTALL:-}" ]; then
  helm dependency build "$chart" >/dev/null
  helm install rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m >/dev/null
fi
imgs="$(kubectl get pods -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' | sort -u)"
echo "$imgs"
if grep -v '^ghcr.io/quenchworks/images/[a-z0-9-]*@sha256:' <<<"$imgs"; then fail "image not from QuenchWorks"; fi

# kubectl port-forward carries TCP only
q() { dig +tcp @127.0.0.1 -p 15353 +time=8 +tries=2 "$@" 2>/dev/null || true; }
a() { q +short "$1" A | grep -v '^;' | tail -1 || true; }  # dig prints its own errors to stdout, after a ;
want() { # <name> <answer>
  local got; got="$(a "$1")"
  [ "$got" = "$2" ] || fail "$1: '$got', want $2"
}
resolves() {
  local got
  for _ in 1 2 3 4 5; do
    got="$(a "$1")"
    case "$got" in 0.0.0.0) break ;; [0-9]*.*) return ;; esac
    sleep 3
  done
  fail "$1 does not resolve: '$got'"
}
refused() { local out; out="$(q "$1" A)"; grep -q 'status: SERVFAIL' <<<"$out" || fail "$1 was not refused: $(grep status: <<<"$out")"; }
forward() {
  [ -z "$pf" ] || { kill "$pf" 2>/dev/null; wait "$pf" 2>/dev/null; } || true
  pf=""
  kubectl rollout status deployment/rtest-blocky --timeout=300s >/dev/null
  for _ in $(seq 60); do
    # port-forward ends when its pod goes away
    if [ -z "$pf" ] || ! kill -0 "$pf" 2>/dev/null; then
      kubectl port-forward svc/rtest-blocky 15353:53 >/dev/null 2>&1 & pf=$!; sleep 2
    fi
    [ "$(a gate.quench-works.com)" = 10.1.2.3 ] && return; sleep 2
  done
  fail "no DNS answer"
}
udp() { # <name>: what a pod gets over UDP
  kubectl delete pod dnsq --ignore-not-found --wait >/dev/null
  kubectl run dnsq --restart=Never --image=ghcr.io/quenchworks/images/busybox:1.38.0 --command -- nslookup "$1" rtest-blocky >/dev/null
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/dnsq --timeout=120s >/dev/null || true
  kubectl logs dnsq
}
works() {
  want gate.quench-works.com 10.1.2.3
  resolves example.com; resolves isc.org
  for n in doubleclick.net googleads.g.doubleclick.net; do want "$n" 0.0.0.0; done
  refused dnssec-failed.org
}

forward; works
want ad.doubleclick.net 0.0.0.0
grep -q '10\.1\.2\.3' <<<"$(udp gate.quench-works.com)" || fail "no answer over UDP"
grep -q '0\.0\.0\.0' <<<"$(udp doubleclick.net)" || fail "not blocked over UDP"
echo "names resolve, listed names are blocked, a broken signature is refused, over TCP and UDP"

# example.com is Blocky's own probe at start, so it does not count
private() {
  kubectl logs -l app.kubernetes.io/name=blocky --tail=-1 > "$w/log"
  [ -s "$w/log" ] || fail "no log at all, so the check for lookups proves nothing"
  if grep -E 'quench-works|isc\.org|dnssec-failed|iana' "$w/log"; then fail "lookups are in the log"; fi
}
private; echo "no lookup in the log"

upgrade() { helm upgrade rtest "$chart" -f "$chart/ci/default-values.yaml" --wait --timeout 10m "$@" >/dev/null; }
sed -n '/^blocky:$/,/^```$/p' "$chart/README.md" | grep -v '^```$' > "$w/own.yaml"
grep -q 'nas.home.arpa' "$w/own.yaml" || fail "no example in the README"
upgrade -f "$w/own.yaml"; forward; works
want nas.home.arpa 192.168.1.20
resolves ad.doubleclick.net
echo "the README's example: its own name answers, the exception resolves, the rest stays blocked"

upgrade; forward
kubectl scale deployment/dns-filter-unbound --replicas=0 >/dev/null
kubectl wait --for=delete pod -l app.kubernetes.io/name=unbound --timeout=120s >/dev/null
got="$(a www.iana.org)"
[ -z "$got" ] || fail "without Unbound a new name still resolved: $got"
want doubleclick.net 0.0.0.0
# a lookup that fails is an error in the log, but without its name
private
grep -q 'error on processing request' "$w/log" || fail "the failed lookup left no error, so the check for its name proves nothing"
echo "without Unbound: no fallback, blocking goes on, the failed lookup is logged without its name"

upgrade
kubectl scale deployment/dns-filter-unbound --replicas=2 >/dev/null
kubectl delete pod -l app.kubernetes.io/instance=rtest --wait >/dev/null
kubectl rollout status deployment/dns-filter-unbound --timeout=300s >/dev/null
forward; works
echo "dns-filter-stack: blocks ads, checks signatures, keeps lookups to itself, works after new pods: ok"
