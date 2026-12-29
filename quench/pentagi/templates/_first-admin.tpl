{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that still has the default password. A Job after the install would leave it open until then. */}}
{{- define "pentagi.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.bootstrap.image.repository .Values.bootstrap.image.digest }}
  imagePullPolicy: {{ .Values.bootstrap.image.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    {{- include "pentagi.dbEnv" . | nindent 4 }}
    - { name: PGSSLMODE, value: {{ .Values.externalDatabase.sslmode | quote }} }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef: { name: {{ include "pentagi.secretName" . }}, key: admin-password }
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      export PGPASSWORD="$DB_PASS"
      q() { psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 -tA "$@"; }
      for i in $(seq 1 120); do
        [ "$(q -c "select count(*) from users where mail = 'admin@pentagi.com'" 2>/dev/null)" = 1 ] && break
        [ "$i" = 120 ] && { echo "the server never seeded admin@pentagi.com"; exit 1; }
        sleep 5
      done
      q -c "create extension if not exists pgcrypto"
      n=$(q -v pw="$ADMIN_PASSWORD" <<'SQL'
      with u as (
        update users set password = crypt(:'pw', gen_salt('bf', 10)), password_change_required = false
        where mail = 'admin@pentagi.com' and password = crypt('admin', password)
        returning 1)
      select count(*) from u;
      SQL
      )
      echo "admin@pentagi.com: seeded password replaced on $n row(s)"
      )
      [ $? = 0 ] || exit 1
      touch /tmp/.first-admin
      trap 'exit 0' TERM; while :; do sleep 3600 & wait $!; done
  readinessProbe:
    exec: { command: ["test", "-f", "/tmp/.first-admin"] }
    periodSeconds: 3
  volumeMounts:
    - { name: tmp, mountPath: /tmp }
  resources:
    requests: { cpu: 10m, memory: 16Mi }
    limits: { cpu: 200m, memory: 64Mi }
{{- end -}}
