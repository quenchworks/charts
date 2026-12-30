{{- define "coturn.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{- define "coturn.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* turnserver.conf. The shared secret is not in it: it comes from the environment, so that it can be your own Secret. */}}
{{- define "coturn.config" -}}
{{- if gt (int .Values.relay.minPort) (int .Values.relay.maxPort) }}{{ fail "coturn: relay.minPort is above relay.maxPort" }}{{ end -}}
listening-port=3478
tls-listening-port=5349
min-port={{ int .Values.relay.minPort }}
max-port={{ int .Values.relay.maxPort }}
fingerprint
use-auth-secret
realm={{ .Values.realm }}
userdb=/tmp/turndb
no-software-attribute
log-file=stdout
simple-log
pidfile="/tmp/turnserver.pid"
{{- if include "quench-common.tls.enabled" . }}
cert=/tls/tls.crt
pkey=/tls/tls.key
dtls
{{- end }}
{{- if .Values.metrics.enabled }}
prometheus
{{- end }}
# not reachable through this server
denied-peer-ip=0.0.0.0-0.255.255.255
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=100.64.0.0-100.127.255.255
denied-peer-ip=127.0.0.0-127.255.255.255
denied-peer-ip=169.254.0.0-169.254.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.0.0.0-192.0.0.255
denied-peer-ip=192.0.2.0-192.0.2.255
denied-peer-ip=192.88.99.0-192.88.99.255
denied-peer-ip=192.168.0.0-192.168.255.255
denied-peer-ip=198.18.0.0-198.19.255.255
denied-peer-ip=198.51.100.0-198.51.100.255
denied-peer-ip=203.0.113.0-203.0.113.255
denied-peer-ip=240.0.0.0-255.255.255.255
denied-peer-ip=::1
denied-peer-ip=64:ff9b::-64:ff9b::ffff:ffff
denied-peer-ip=::ffff:0.0.0.0-::ffff:255.255.255.255
denied-peer-ip=2001::-2001:1ff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=2002::-2002:ffff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff
denied-peer-ip=fe80::-febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff
{{- range .Values.deniedPeers }}
denied-peer-ip={{ . }}
{{- end }}
{{- range .Values.allowedPeers }}
allowed-peer-ip={{ . }}
{{- end }}
{{- with .Values.config }}
{{ . | trim }}
{{- end }}
{{- end -}}
