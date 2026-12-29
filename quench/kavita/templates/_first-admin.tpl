{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "kavita.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "5000" }
    - { name: ADMIN_EMAIL, value: {{ tpl .Values.admin.email . | quote }} }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "kavita.secretName" . }}
          key: admin-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      pw=$(printf '%s' "$ADMIN_PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
      for i in $(seq 1 150); do st=$(wget -q -O - "$U/api/admin/exists" 2>/dev/null) && break; sleep 2; done
      if [ "$st" = false ]; then
        wget -q -O /dev/null --header 'Content-Type: application/json' \
          --post-data "{\"username\":\"admin\",\"email\":\"$ADMIN_EMAIL\",\"password\":\"$pw\"}" "$U/api/account/register"
        echo "admin account created"
      elif [ "$st" = true ]; then
        echo "an administrator already exists, nothing to do"; exit 0
      else
        echo "Kavita did not answer: $st"; exit 1
      fi
      wget -q -O - --header 'Content-Type: application/json' --post-data "{\"username\":\"admin\",\"password\":\"$pw\"}" "$U/api/account/login" \
        > /tmp/admin.json || true
      grep '"token"' /tmp/admin.json > /dev/null || { echo "admin cannot sign in with the password in the Secret"; exit 1; }
      echo "admin signs in"
      {{- if .Values.openid.enabled }}
      # people from the provider get an account at their first sign-in, and their roles come from the provider
      T="Authorization: Bearer $(sed 's/.*"token":"\([^"]*\)".*/\1/' /tmp/admin.json)"
      wget -q -O /tmp/settings.json --header "$T" "$U/api/settings"
      sed -i 's/"provisionAccounts":false/"provisionAccounts":true/; s/"syncUserSettings":false/"syncUserSettings":true/
        {{ with .Values.openid.rolesClaim }}s|"rolesClaim":"[^"]*"|"rolesClaim":"{{ . }}"|; {{ end }}s|"providerName":"[^"]*"|"providerName":"{{ .Values.openid.name }}"|' /tmp/settings.json
      wget -q -O - --header 'Content-Type: application/json' --header "$T" --post-file /tmp/settings.json "$U/api/settings" \
        | grep '"provisionAccounts":true' > /dev/null || { echo "Kavita did not take the sign-in settings"; exit 1; }
      echo "accounts and roles come from {{ .Values.openid.name }}"
      {{- end }}
      rm -f /tmp/admin.json /tmp/settings.json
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
