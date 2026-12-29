{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "jellyfin.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "8096" }
    - name: ADMIN_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "jellyfin.secretName" . }}
          key: admin-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      pw=$(printf '%s' "$ADMIN_PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
      C='MediaBrowser Client="quench", Device="bootstrap", DeviceId="quench-bootstrap", Version="1"'
      # while it starts, a small stand-in server answers here with "startupWizardCompleted" in lower case
      for i in $(seq 1 150); do st=$(wget -q -O - "$U/System/Info/Public" 2>/dev/null || true); case "$st" in *'"StartupWizardCompleted":'*) break;; esac; sleep 2; done
      case "$st" in
        *'"StartupWizardCompleted":true'*) echo "already set up, nothing to do"; exit 0;;
        *'"StartupWizardCompleted":false'*) ;;
        *) echo "Jellyfin did not answer: $st"; exit 1;;
      esac
      post() { wget -q -O - --header "Authorization: $C" --header 'Content-Type: application/json' --post-data "$2" "$U$1"; }
      post /Startup/Configuration '{"UICulture":"en-US","MetadataCountryCode":"US","PreferredMetadataLanguage":"en"}'
      wget -q -O /dev/null --header "Authorization: $C" "$U/Startup/User"   # creates the first user
      post /Startup/User "{\"Name\":\"admin\",\"Password\":\"$pw\"}"
      post /Startup/Complete '{}'
      echo "admin account created"
      post /Users/AuthenticateByName "{\"Username\":\"admin\",\"Pw\":\"$pw\"}" \
        | grep '"AccessToken"' > /dev/null || { echo "admin cannot sign in with the password in the Secret"; exit 1; }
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
