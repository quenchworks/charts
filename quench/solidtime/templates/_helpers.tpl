{{/* Every port Solidtime listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "solidtime.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "solidtime.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "solidtime.secretName" -}}
{{- .Values.appKey.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "solidtime.url" -}}
{{- .Values.appURL | default (printf "%s://localhost:8080" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true"))) -}}
{{- end -}}

{{/* The bundled PostgreSQL makes auth.username its superuser, with the password in its own Secret. */}}
{{- define "solidtime.dbPassword" -}}
{{- if .Values.postgresql.enabled -}}
{ name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else if .Values.externalDatabase.existingSecret -}}
{ name: {{ .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- else -}}
{ name: {{ include "quench-common.fullname" . }}, key: db-password }
{{- end -}}
{{- end -}}

{{- define "solidtime.env" -}}
- name: APP_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "solidtime.secretName" . }}, key: app-key }
- { name: APP_URL, value: {{ include "solidtime.url" . | quote }} }
{{- if .Values.postgresql.enabled }}
- { name: DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: DB_DATABASE, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: DB_USERNAME, value: {{ .Values.postgresql.auth.username | quote }} }
{{- else }}
{{- with .Values.externalDatabase }}
- { name: DB_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .host | quote }} }
- { name: DB_PORT, value: {{ .port | quote }} }
- { name: DB_DATABASE, value: {{ .database | quote }} }
- { name: DB_USERNAME, value: {{ .username | quote }} }
- { name: DB_SSL_MODE, value: {{ .sslMode | quote }} }
{{- end }}
{{- end }}
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: {{ include "solidtime.dbPassword" . }}
- { name: ADMIN_NAME, value: {{ .Values.admin.name | quote }} }
- { name: ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- { name: ADMIN_TIMEZONE, value: {{ .Values.admin.timezone | quote }} }
- { name: ADMIN_CURRENCY, value: {{ .Values.admin.currency | quote }} }
- name: ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
{{- $https := toString (hasPrefix "https://" (include "solidtime.url" .)) }}
{{- range $k, $v := merge (deepCopy .Values.settings) (dict "APP_FORCE_HTTPS" $https "SESSION_SECURE_COOKIE" $https) }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
