{{/* The first administrator. A container next to the server: until it is done the Pod is not ready, so the Service
     sends no visitor to a server that nobody owns. */}}
{{- define "zoraxy.firstAdmin" -}}
- name: first-admin
  image: {{ printf "%s@%s" .Values.busybox.repository .Values.busybox.digest }}
  imagePullPolicy: {{ .Values.busybox.pullPolicy }}
  securityContext:
    {{- include "quench-common.containerSecurityContext" . | nindent 4 }}
  env:
    - { name: HOST, value: 127.0.0.1 }
    - { name: PORT, value: {{ .Values.adminPort | quote }} }
    - { name: ADMIN, value: {{ .Values.auth.username | quote }} }
    - name: PASSWORD
      valueFrom:
        secretKeyRef: { name: {{ include "zoraxy.secretName" . }}, key: password }
  command: ["/bin/sh", "-c"]
  args:
    - |
      (
      set -e
      nl=$(printf '\r\n.'); nl=${nl%.}
      # a raw HTTP/1.0 request, the answer on stdout (busybox wget keeps no cookies)
      req() { { printf '%s' "$1"; sleep 2; } | nc "$HOST" "$PORT" | tr -d '\r'; }
      for i in $(seq 1 150); do wget -q -O /dev/null "http://$HOST:$PORT/login.html" && break; sleep 2; done
      users=$(req "GET /api/auth/userCount HTTP/1.0${nl}Host: $HOST${nl}${nl}" | tail -n 1)
      case "$users" in
        0) ;;
        [1-9]*) echo "an account is there: nothing to do"; exit 0 ;;
        *) echo "cannot read the number of accounts"; exit 1 ;;
      esac
      # the panel takes a form only with the cookie and the token of its own page
      page=$(req "GET /login.html HTTP/1.0${nl}Host: $HOST${nl}${nl}")
      cookie=$(printf '%s\n' "$page" | sed -n 's/^Set-Cookie: \(zoraxy_csrf=[^;]*\).*/\1/p')
      token=$(printf '%s\n' "$page" | sed -n 's/.*name="zoraxy.csrf.Token" content="\([^"]*\)".*/\1/p' | sed 's/&#43;/+/g')
      enc() { printf '%s' "$1" | sed 's/%/%25/g; s/&/%26/g; s/+/%2B/g; s/=/%3D/g'; }
      form="username=$(enc "$ADMIN")&password=$(enc "$PASSWORD")"
      out=$(req "POST /api/auth/register HTTP/1.0${nl}Host: $HOST${nl}Origin: http://$HOST${nl}Referer: http://$HOST/${nl}Cookie: $cookie${nl}X-CSRF-Token: $token${nl}Content-Type: application/x-www-form-urlencoded${nl}Content-Length: ${#form}${nl}${nl}$form" | tail -n 1)
      [ "$out" = '"OK"' ] || { echo "cannot create the account $ADMIN: $out"; exit 1; }
      echo "account $ADMIN created"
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
