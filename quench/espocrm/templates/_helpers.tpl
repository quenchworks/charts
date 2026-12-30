{{/* Every port EspoCRM listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "espocrm.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "espocrm.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "espocrm.url" -}}
{{- .Values.siteUrl | default (printf "%s://localhost:8080" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true"))) -}}
{{- end -}}

{{/* The bundled PostgreSQL makes auth.username its superuser, with the password in its own Secret. */}}
{{- define "espocrm.dbPassword" -}}
{{- if .Values.postgresql.enabled -}}
{ name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else if .Values.externalDatabase.existingSecret -}}
{ name: {{ .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- else -}}
{ name: {{ include "quench-common.fullname" . }}, key: db-password }
{{- end -}}
{{- end -}}

{{- define "espocrm.env" -}}
- { name: ESPOCRM_SITE_URL, value: {{ include "espocrm.url" . | quote }} }
{{- if .Values.postgresql.enabled }}
- { name: ESPOCRM_DATABASE_PLATFORM, value: Postgresql }
- { name: ESPOCRM_DATABASE_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: ESPOCRM_DATABASE_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: ESPOCRM_DATABASE_USER, value: {{ .Values.postgresql.auth.username | quote }} }
{{- else }}
{{- with .Values.externalDatabase }}
- { name: ESPOCRM_DATABASE_PLATFORM, value: {{ .platform | quote }} }
- { name: ESPOCRM_DATABASE_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .host | quote }} }
- { name: ESPOCRM_DATABASE_PORT, value: {{ .port | quote }} }
- { name: ESPOCRM_DATABASE_NAME, value: {{ .database | quote }} }
- { name: ESPOCRM_DATABASE_USER, value: {{ .username | quote }} }
{{- end }}
{{- end }}
- name: ESPOCRM_DATABASE_PASSWORD
  valueFrom:
    secretKeyRef: {{ include "espocrm.dbPassword" . }}
- { name: ESPOCRM_ADMIN_USERNAME, value: {{ .Values.admin.username | quote }} }
- name: ESPOCRM_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
