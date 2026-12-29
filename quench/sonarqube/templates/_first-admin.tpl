{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that still has the default password. A Job after the install would leave it open until then. */}}
{{- define "sonarqube.firstAdmin" -}}
- name: first-admin
  image: {{ include "quench-common.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  # no wget or curl in the image: HTTP/1.0 over bash's /dev/tcp
  command: ["/bin/bash", "-c"]
  args:
    - |
      (
      set -eu
      H=127.0.0.1; P=9000
      req() { # <method> <path> [user:pass] [form body]
        local auth="" body="${4:-}"
        [ -n "${3:-}" ] && auth="Authorization: Basic $(printf %s "$3" | base64 | tr -d '\n')"$'\r\n'
        exec 3<>"/dev/tcp/$H/$P"
        printf '%s %s HTTP/1.0\r\nHost: %s\r\n%sContent-Type: application/x-www-form-urlencoded\r\nContent-Length: %s\r\n\r\n%s' \
          "$1" "$2" "$H" "$auth" "${#body}" "$body" >&3
        cat <&3; exec 3<&-
      }
      until s="$(req GET /api/system/status 2>/dev/null)" && grep -Eq '"status":"(UP|DB_MIGRATION_NEEDED|DB_MIGRATION_RUNNING)"' <<<"$s"; do sleep 5; done
      # after an upgrade the database waits for the admin at /setup, and the password is set already
      if ! grep -q '"status":"UP"' <<<"$s"; then echo "database migration pending: open /setup"; exit 0; fi
      if req GET /api/authentication/validate "admin:$PW" | grep -q '"valid":true'; then
        echo "admin password already set"; exit 0
      fi
      if req GET /api/authentication/validate admin:admin | grep -q '"valid":false'; then
        echo "somebody changed the password in the app: it stays"; exit 0
      fi
      req POST /api/users/change_password admin:admin "login=admin&previousPassword=admin&password=$PW" | head -1
      req GET /api/authentication/validate "admin:$PW" | grep -q '"valid":true'
      echo "admin password set"
      )
      [ $? = 0 ] || exit 1
      touch /tmp/.first-admin
      trap 'exit 0' TERM; while :; do sleep 3600 & wait $!; done
  readinessProbe:
    exec: { command: ["test", "-f", "/tmp/.first-admin"] }
    periodSeconds: 3
  volumeMounts:
    - { name: tmp, mountPath: /tmp }
  env:
    - name: PW
      valueFrom:
        secretKeyRef:
          name: {{ include "sonarqube.adminSecret" . }}
          key: password
  resources:
    requests: { cpu: 10m, memory: 16Mi }
    limits: { cpu: 100m, memory: 64Mi }
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
{{- end -}}
