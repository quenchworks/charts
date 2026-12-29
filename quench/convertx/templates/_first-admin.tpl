{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. A Job after the install would leave it open until then. */}}
{{- define "convertx.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: "3000" }
    - { name: EMAIL, value: {{ .Values.auth.email | quote }} }
    - name: PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "convertx.secretName" . }}
          key: password
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      # post <path> <form>: a raw HTTP/1.0 POST, headers and body on stdout (busybox wget re-POSTs on redirects)
      post() { { printf 'POST %s HTTP/1.0\r\nHost: %s\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: %s\r\n\r\n%s' "$1" "$HOST" "${#2}" "$2"; sleep 3; } | nc "$HOST" "$PORT"; }
      enc() { printf '%s' "$1" | sed 's/%/%25/g; s/&/%26/g; s/+/%2B/g; s/=/%3D/g; s/@/%40/g'; }
      form="email=$(enc "$EMAIL")&password=$(enc "$PASSWORD")"
      # a sign-in sets a non-empty auth cookie (Bun writes the header name in lower case)
      signin() { post /login "$form" | grep -qiE '^set-cookie: auth=[^;]+'; }
      for i in $(seq 1 150); do wget -q -O /dev/null "http://$HOST:$PORT/healthcheck" && break; sleep 2; done
      if signin; then echo "account $EMAIL already set up"; exit 0; fi
      post /register "$form" >/dev/null
      if ! signin; then
        # /setup answers with the form only while there is no account, and leads elsewhere after that
        { printf 'GET /setup HTTP/1.0\r\nHost: %s\r\n\r\n' "$HOST"; sleep 2; } | nc "$HOST" "$PORT" | head -1 | grep -q ' 302 ' || { echo "cannot create the account $EMAIL"; exit 1; }
        echo "the password in the Secret does not sign in: the account that is there stays"; exit 0
      fi
      echo "account $EMAIL created"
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
