{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "arcane.ports" -}}
{{- toJson (list (dict "name" "http" "port" 3552 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "arcane.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Server settings. The database is SQLite on the data volume. */}}
{{- define "arcane.env" -}}
- name: ARCANE_ENCRYPTION_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "arcane.secretName" . }}, key: encryption-key }
- { name: ARCANE_DEFAULT_ADMIN_USERNAME, value: {{ .Values.adminUsername | quote }} }
- name: ARCANE_DEFAULT_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "arcane.secretName" . }}, key: admin-password }
{{- if .Values.docker.sidecar.enabled }}
- { name: DOCKER_HOST, value: "tcp://127.0.0.1:2375" }
{{- else }}
- { name: DOCKER_HOST, value: {{ required "docker.host is required when docker.sidecar.enabled=false" .Values.docker.host | quote }} }
{{- end }}
{{- with .Values.appUrl }}
- { name: ARCANE_APP_URL, value: {{ trimSuffix "/" . | quote }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
