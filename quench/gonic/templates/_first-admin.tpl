{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "gonic.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "4747" }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "gonic.secretName" . }}
          key: admin-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      ping() { wget -q -O - "$U/rest/ping.view?u=admin&p=$1&v=1.16.1&c=bootstrap&f=json" 2>/dev/null; }
      # any JSON answer (even "wrong password") means gonic is up
      for i in $(seq 1 150); do ping x | grep -q '"status"' && break; sleep 2; done
      if ping "$ADMIN_PASSWORD" | grep -q '"status":"ok"'; then echo "admin password already set"; exit 0; fi
      if ! ping admin | grep -q '"status":"ok"'; then
        # 40: wrong name or password
        ping admin | grep -q '"code":40' || { echo "gonic does not answer to a sign-in"; exit 1; }
        echo "somebody changed the password in the app: it stays"; exit 0
      fi
      post() { { printf 'POST %s HTTP/1.0\r\nHost: %s\r\nContent-Type: application/x-www-form-urlencoded\r\n%bContent-Length: %s\r\n\r\n%s' "$1" "$HOST" "$3" "${#2}" "$2"; sleep 3; } | nc "$HOST" "$PORT"; }
      cookie=$(post /admin/login_do "username=admin&password=admin" "" | sed -n 's/^Set-Cookie: \([^;]*\).*/\1/p' | head -1)
      [ -n "$cookie" ] || { echo "gonic gave no session for admin/admin"; exit 1; }
      pw=$(printf '%s' "$ADMIN_PASSWORD" | sed 's/%/%25/g; s/&/%26/g; s/+/%2B/g; s/=/%3D/g')
      post "/admin/change_password_do?user=admin" "password_one=$pw&password_two=$pw" "Cookie: $cookie\r\nReferer: $U/admin/change_password?user=admin\r\n" >/dev/null
      ping "$ADMIN_PASSWORD" | grep -q '"status":"ok"' || { echo "the new admin password does not work"; exit 1; }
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
  resources:
    requests: { cpu: 5m, memory: 8Mi }
    limits: { cpu: 100m, memory: 32Mi }
{{- end -}}
