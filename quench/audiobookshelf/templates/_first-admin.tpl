{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "audiobookshelf.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "13378" }
    - name: ROOT_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "audiobookshelf.secretName" . }}
          key: root-password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      U="http://$HOST:$PORT"
      for i in $(seq 1 150); do st=$(wget -q -O - "$U/status" 2>/dev/null) && break; sleep 2; done
      [ -n "$st" ] || { echo "Audiobookshelf did not answer /status"; exit 1; }
      pw=$(printf '%s' "$ROOT_PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
      if echo "$st" | grep -q '"isInit":false'; then
        wget -q -O /dev/null --header 'Content-Type: application/json' \
          --post-data "{\"newRoot\":{\"username\":\"root\",\"password\":\"$pw\"}}" "$U/init"
        echo "root account created"
      elif echo "$st" | grep -q '"isInit":true'; then
        echo "root account already exists"; exit 0
      else
        echo "Audiobookshelf did not say whether it has a root account: $st"; exit 1
      fi
      wget -q -O - --header 'Content-Type: application/json' --header 'x-return-tokens: true' \
        --post-data "{\"username\":\"root\",\"password\":\"$pw\"}" "$U/login" | grep -q '"accessToken"' \
        || { echo "root cannot sign in with the password in the Secret"; exit 1; }
      echo "root signs in"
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
