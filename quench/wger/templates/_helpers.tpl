{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "wger.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "wger.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "wger.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "wger.siteUrl" -}}
{{- .Values.siteUrl | default (printf "http://%s.%s:%v" (include "quench-common.fullname" .) .Release.Namespace .Values.service.port) | trimSuffix "/" -}}
{{- end -}}

{{/* wger's settings. The PostgreSQL password comes from the subchart's own Secret. */}}
{{- define "wger.env" -}}
- name: SECRET_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "wger.secretName" . }}, key: secret-key }
- name: WGER_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "wger.secretName" . }}, key: admin-password }
- { name: SITE_URL, value: {{ include "wger.siteUrl" . | quote }} }
- { name: CSRF_TRUSTED_ORIGINS, value: {{ include "wger.siteUrl" . | quote }} }
{{- if .Values.ingress.enabled }}
- { name: X_FORWARDED_PROTO_HEADER_SET, value: "True" }
{{- end }}
{{- if .Values.postgresql.enabled }}
- { name: DJANGO_DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: DJANGO_DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- { name: DJANGO_DB_DATABASE, value: {{ .Values.postgresql.auth.database | quote }} }
- name: DJANGO_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: DJANGO_DB_HOST, value: {{ required "externalDatabase.host (or postgresql.enabled)" .Values.externalDatabase.host | quote }} }
- { name: DJANGO_DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: DJANGO_DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
- { name: DJANGO_DB_DATABASE, value: {{ .Values.externalDatabase.database | quote }} }
- name: DJANGO_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
