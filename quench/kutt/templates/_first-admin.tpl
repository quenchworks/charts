{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "kutt.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "3000" }
    - { name: ADMIN_EMAIL, value: {{ required "admin.email is required" .Values.admin.email | quote }} }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "kutt.secretName" . }}
          key: admin-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      for i in $(seq 1 150); do wget -q -O /dev/null "$U/api/v2/health" 2>/dev/null && break; sleep 2; done
      pw=$(printf '%s' "$ADMIN_PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
      body="{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$pw\"}"
      # 201 creates the admin; once a user exists Kutt answers 400 and changes nothing
      if wget -q -O /dev/null --header 'Content-Type: application/json' --header 'Accept: application/json' \
        --post-data "$body" "$U/api/v2/auth/create-admin" 2>/dev/null; then
        echo "admin account created"
      else
        # the form for the first admin leads to the sign-in once there is an account
        { printf 'GET /create-admin HTTP/1.0\r\nHost: %s\r\n\r\n' "$HOST"; sleep 2; } | nc "$HOST" "$PORT" | head -1 | grep -q ' 302 ' || { echo "cannot create the admin"; exit 1; }
        echo "an account already exists"; exit 0
      fi
      wget -q -O - --header 'Content-Type: application/json' --header 'Accept: application/json' \
        --post-data "$body" "$U/api/v2/auth/login" | grep -q '"token"' \
        || { echo "$ADMIN_EMAIL cannot sign in with the password in the Secret"; exit 1; }
      echo "admin signs in"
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
