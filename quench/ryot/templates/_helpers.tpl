{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "ryot.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "ryot.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Ryot settings. The PostgreSQL password comes from the subchart's own Secret, spliced into DATABASE_URL by
     Kubernetes $(VAR) expansion (generated passwords are alphanumeric, URL-safe). */}}
{{- define "ryot.env" -}}
- name: SESSION_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "ryot.secretName" . }}, key: session-secret }
- name: SERVER_ADMIN_ACCESS_TOKEN
  valueFrom:
    secretKeyRef: { name: {{ include "ryot.secretName" . }}, key: admin-access-token }
{{- if .Values.postgresql.enabled }}
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
- { name: DATABASE_URL, value: "postgres://{{ .Values.postgresql.auth.username }}:$(DB_PASSWORD)@{{ .Release.Name }}-postgresql:5432/{{ .Values.postgresql.auth.database }}" }
{{- else if .Values.externalDatabase.existingSecret }}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- else }}
{{- fail "set postgresql.enabled, or externalDatabase.existingSecret with a DATABASE_URL" }}
{{- end }}
- { name: DISABLE_TELEMETRY, value: {{ .Values.disableTelemetry | quote }} }
{{- /* upstream defaults FRONTEND_URL to its hosted app, so links in notifications would point there */}}
- { name: FRONTEND_URL, value: {{ .Values.frontendUrl | default (printf "http://%s.%s:%v" (include "quench-common.fullname" .) .Release.Namespace .Values.service.port) | trimSuffix "/" | quote }} }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
