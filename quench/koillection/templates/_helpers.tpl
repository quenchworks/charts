{{/* Every port Koillection listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "koillection.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "koillection.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "koillection.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "koillection.env" -}}
{{- $s := include "koillection.secretName" . -}}
- name: APP_SECRET
  valueFrom:
    secretKeyRef: { name: {{ $s }}, key: app-secret }
- name: JWT_PASSPHRASE
  valueFrom:
    secretKeyRef: { name: {{ $s }}, key: jwt-passphrase }
- { name: KOILLECTION_ADMIN_USERNAME, value: {{ .Values.admin.username | quote }} }
{{- with .Values.admin.email }}
- { name: KOILLECTION_ADMIN_EMAIL, value: {{ . | quote }} }
{{- end }}
- name: KOILLECTION_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ $s }}, key: admin-password }
{{- if .Values.postgresql.enabled }}
- { name: DB_DRIVER, value: pdo_pgsql }
- { name: DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: DB_PORT, value: "5432" }
- { name: DB_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- { name: DB_VERSION, value: "18" }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: DB_DRIVER, value: {{ .Values.externalDatabase.driver | quote }} }
- { name: DB_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host | quote }} }
- { name: DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: DB_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- { name: DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
- { name: DB_VERSION, value: {{ .Values.externalDatabase.version | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
