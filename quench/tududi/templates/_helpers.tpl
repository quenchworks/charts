{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "tududi.ports" -}}
{{- toJson (list (dict "name" "http" "port" 3002 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "tududi.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "tududi.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* tududi's settings: the session secret and the first user's password from the Secret, the bundled PostgreSQL or
     an external one (tududi 2.x has no SQLite), and the settings map. */}}
{{- define "tududi.env" -}}
- name: TUDUDI_SESSION_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "tududi.secretName" . }}, key: session-secret }
{{- with .Values.admin.email }}
- { name: TUDUDI_USER_EMAIL, value: {{ . | quote }} }
- name: TUDUDI_USER_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "tududi.secretName" $ }}, key: admin-password }
{{- end }}
{{- if .Values.postgresql.enabled }}
- { name: DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: DB_PORT, value: "5432" }
- { name: DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- { name: DB_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else if .Values.externalDatabase.host }}
- { name: DB_HOST, value: {{ .Values.externalDatabase.host | quote }} }
- { name: DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
- { name: DB_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- else }}
{{- fail "tududi needs PostgreSQL: set postgresql.enabled, or externalDatabase.host" }}
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
