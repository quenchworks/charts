{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "trilium.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "8080" }
    - name: PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "trilium.secretName" . }}
          key: password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      # post <path> <content-type> <body>: a raw HTTP/1.0 POST, headers and body on stdout
      post() { { printf 'POST %s HTTP/1.0\r\nHost: %s\r\nContent-Type: %s\r\nContent-Length: %s\r\n\r\n%s' "$1" "$HOST" "$2" "${#3}" "$3"; sleep 3; } | nc "$HOST" "$PORT"; }
      json=$(printf '%s' "$PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
      enc=$(printf '%s' "$PASSWORD" | sed 's/%/%25/g; s/&/%26/g; s/+/%2B/g; s/=/%3D/g')
      # ETAPI answers 201 with a token once the document exists and the password matches
      signin() { post /etapi/auth/login application/json "{\"password\":\"$json\"}" | head -1 | grep -q ' 201 '; }
      for i in $(seq 1 150); do wget -q -O /dev/null "http://$HOST:$PORT/" && break; sleep 2; done
      if signin; then echo "document and password already set up"; exit 0; fi
      post "/api/setup/new-document?skipDemoDb" application/json '{}' | head -1
      set=$(post /set-password application/x-www-form-urlencoded "password1=$enc&password2=$enc"); echo "$set" | head -1
      signin || {
        # Trilium leads to the sign-in when it set the password, and when there is one already
        echo "$set" | grep -qi '^location: .*login' || { echo "cannot set the password"; exit 1; }
        echo "somebody changed the password in the app: it stays"; exit 0; }
      echo "document created and password set"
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
