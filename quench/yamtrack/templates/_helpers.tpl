{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "yamtrack.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "yamtrack.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "yamtrack.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Yamtrack's settings. The bundled PostgreSQL, an external one (externalDatabase.host), or else SQLite on the data
     volume. Valkey's password comes from the subchart's Secret and is spliced into REDIS_URL by Kubernetes $(VAR)
     expansion (generated passwords are alphanumeric, URL-safe). */}}
{{- define "yamtrack.env" -}}
- name: SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "yamtrack.secretName" . }}, key: secret-key }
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
{{- end }}
{{- if .Values.valkey.enabled }}
- name: KV_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
- { name: REDIS_URL, value: "redis://:$(KV_PASSWORD)@{{ .Release.Name }}-valkey:6379" }
{{- else if .Values.externalRedis.existingSecret }}
- name: REDIS_URL
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} }
{{- else }}
{{- fail "set valkey.enabled, or externalRedis.existingSecret with a redis:// URL" }}
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
