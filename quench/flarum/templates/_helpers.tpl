{{/* Every port Flarum listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "flarum.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "flarum.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "flarum.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "flarum.url" -}}
{{- .Values.url | default (printf "%s://%s.%s:%d" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) (include "quench-common.fullname" .) .Release.Namespace (int .Values.service.port)) -}}
{{- end -}}

{{- define "flarum.env" -}}
- { name: FLARUM_URL, value: {{ include "flarum.url" . | quote }} }
- { name: FLARUM_TITLE, value: {{ .Values.title | quote }} }
- { name: FLARUM_ADMIN_USERNAME, value: {{ .Values.admin.username | quote }} }
- { name: FLARUM_ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- name: FLARUM_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "flarum.secretName" . }}, key: admin-password }
{{- if .Values.postgresql.enabled }}
- { name: FLARUM_DB_DRIVER, value: pgsql }
- { name: FLARUM_DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: FLARUM_DB_PORT, value: "5432" }
- { name: FLARUM_DB_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: FLARUM_DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- name: FLARUM_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: FLARUM_DB_DRIVER, value: {{ .Values.externalDatabase.driver | quote }} }
- { name: FLARUM_DB_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host | quote }} }
- { name: FLARUM_DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: FLARUM_DB_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- { name: FLARUM_DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
{{- with .Values.externalDatabase.prefix }}
- { name: FLARUM_DB_PREFIX, value: {{ . | quote }} }
{{- end }}
- name: FLARUM_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
