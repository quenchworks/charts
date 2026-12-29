{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "cloudreve.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "5212" }
    - { name: ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
    - { name: REGISTER, value: {{ ternary "1" "0" .Values.registration.enabled | quote }} }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "cloudreve.secretName" . }}
          key: admin-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      for i in $(seq 1 150); do wget -q -O /dev/null "$U/api/v4/site/ping" && break; sleep 2; done
      body="{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$ADMIN_PASSWORD\",\"language\":\"en-US\"}"
      # registers the first account (the admin); on upgrade it answers that the email is taken
      reg=$(wget -q -O - --header 'Content-Type: application/json' --post-data "$body" "$U/api/v4/user" || true); echo "$reg"
      tok=$(wget -q -O - --header 'Content-Type: application/json' --post-data "$body" "$U/api/v4/session/token" | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')
      if [ -z "$tok" ]; then
        # 40032: the address is taken, 40019: registration is off. Both mean that there is an administrator.
        echo "$reg" | grep -qE '"code":(40032|40019)' || { echo "the administrator cannot sign in"; exit 1; }
        echo "somebody changed the administrator in the app: it stays. registration.enabled was not applied: set it in the admin panel."; exit 0
      fi
      data="{\"settings\":{\"register_enabled\":\"$REGISTER\"}}"
      # keep nc's input open: if it half-closes right after sending, Go cancels the request mid-save
      resp=$( { printf 'PATCH /api/v4/admin/settings HTTP/1.0\r\nHost: %s\r\nAuthorization: Bearer %s\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' "$HOST" "$tok" "${#data}" "$data"; sleep 3; } | nc "$HOST" "$PORT")
      echo "$resp" | grep -q '"code":40008' && { echo "$ADMIN_EMAIL is not an administrator: another account is, and it stays"; exit 0; }
      echo "$resp" | grep -q '"code":0' || { echo "setting register_enabled failed:"; echo "$resp" | tail -3; exit 1; }
      echo "admin ready, register_enabled=$REGISTER"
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
