{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "traccar.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "8082" }
    - { name: ADMIN_EMAIL, value: {{ tpl .Values.admin.email . | quote }} }
    - { name: ALLOW_REGISTRATION, value: {{ .Values.allowRegistration | quote }} }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef: { name: {{ include "traccar.secretName" . }}, key: admin-password }
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      for i in $(seq 1 150); do wget -q -O /dev/null "$U/api/server" 2>/dev/null && break; sleep 2; done
      js() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
      AUTH="Authorization: Basic $(printf '%s:%s' "$ADMIN_EMAIL" "$ADMIN_PASSWORD" | base64 | tr -d '\n')"
      if wget -q -O /dev/null --header "$AUTH" "$U/api/users" 2>/dev/null; then
        echo "admin already signs in"
      else
        wget -q -O /dev/null --header 'Content-Type: application/json' \
          --post-data "{\"name\":\"admin\",\"email\":\"$(js "$ADMIN_EMAIL")\",\"password\":\"$(js "$ADMIN_PASSWORD")\"}" "$U/api/users" \
          || {
            wget -q -O - "$U/api/server" | grep -q '"newServer":false' || { echo "cannot create the admin"; exit 1; }
            echo "the password in the Secret does not sign in, and there is an account: it stays"; exit 0; }
        wget -q -O /dev/null --header "$AUTH" "$U/api/users" || { echo "the admin cannot sign in"; exit 1; }
        echo "admin created"
      fi
      wget -q -O - --header "$AUTH" "$U/api/users" | grep -q '"administrator":true' || { echo "the account is not an administrator"; exit 1; }
      if [ "$ALLOW_REGISTRATION" != true ]; then
        srv=$(wget -q -O - --header "$AUTH" "$U/api/server")
        if echo "$srv" | grep -q '"registration":true'; then
          body=$(echo "$srv" | sed 's/"registration":true/"registration":false/')
          { printf 'PUT /api/server HTTP/1.1\r\nHost: %s\r\n%s\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
            "$HOST" "$AUTH" "$(printf '%s' "$body" | wc -c)" "$body"; sleep 2; } | nc "$HOST" "$PORT" | head -1 | grep ' 200 ' \
            || { echo "PUT /api/server did not answer 200"; exit 1; }
        fi
        wget -q -O - "$U/api/server" | grep -q '"registration":false' || { echo "registration is still open"; exit 1; }
        echo "self-registration off"
      fi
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
