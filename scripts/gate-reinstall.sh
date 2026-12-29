#!/usr/bin/env bash
# Uninstall and install again on the old data, on the current kind cluster. Usage: gate-reinstall.sh [chart...]
# Passes when a value that was written before `helm uninstall` is read afterwards with the generated password.
set -euo pipefail
[ $# -gt 0 ] || set -- postgresql mysql mariadb mongodb
for c in "$@"; do
  r="re-$c"; svc="$r-$c"; pod="$svc-0"
  secret() { kubectl get secret "$svc" -o jsonpath="{.data.$1}" | base64 -d; }
  ask() { # ask <statement>: sign in over the network with the password in the Secret
    case "$c" in
      postgresql) kubectl exec "$pod" -- env PGPASSWORD="$(secret postgres-password)" psql -h "$svc" -U postgres -d postgres -tAc "$1" ;;
      mysql) kubectl exec "$pod" -- mysql -h "$svc" -uroot -p"$(secret mysql-root-password)" -N -B -e "$1" ;;
      mariadb) kubectl exec "$pod" -- mariadb -h "$svc" -uroot -p"$(secret mariadb-root-password)" -N -B -e "$1" ;;
      mongodb) kubectl exec "$pod" -- mongosh --quiet "mongodb://root:$(secret mongodb-root-password)@$svc:27017/gate?authSource=admin" --eval "$1" ;;
      *) echo "gate-reinstall.sh does not know $c" >&2; return 1 ;;
    esac
  }
  retry() { for _ in $(seq 1 40); do ask "$1" 2>/dev/null && return; sleep 3; done; ask "$1"; }
  case "$c" in
    postgresql) put="create table gate as select 'quench-42' as v"; get="select v from gate" ;;
    mongodb) put="db.gate.insertOne({v: 'quench-42'})"; get="db.gate.findOne().v" ;;
    *) put="create database gate; create table gate.t as select 'quench-42' as v"; get="select v from gate.t" ;;
  esac
  helm install "$r" "quench/$c" --wait --timeout 6m >/dev/null
  ping="select 1"; [ "$c" != mongodb ] || ping="1"
  retry "$ping" >/dev/null
  ask "$put" >/dev/null
  helm uninstall "$r" --wait >/dev/null
  helm install "$r" "quench/$c" --wait --timeout 6m >/dev/null
  got="$(retry "$get" | tail -1)" # mongosh warns about its read-only home first
  [ "$got" = quench-42 ] || { echo "::error::$c: read '$got' after the reinstall"; kubectl logs "$pod" --tail 20; exit 1; }
  echo "$c: uninstalled, installed again, old data read with the generated password: ok"
  helm uninstall "$r" --wait >/dev/null; kubectl delete secret "$svc" >/dev/null; kubectl delete pvc -l "app.kubernetes.io/instance=$r" >/dev/null
done
