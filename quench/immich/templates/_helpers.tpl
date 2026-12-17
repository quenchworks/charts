{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "immich.ports" -}}
{{- toJson (list (dict "name" "http" "port" 2283 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "immich.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Immich settings. PostgreSQL and Valkey passwords come from the subcharts' own Secrets. */}}
{{- define "immich.env" -}}
- { name: DB_VECTOR_EXTENSION, value: pgvector }
{{- if .Values.postgresql.enabled }}
- { name: DB_HOSTNAME, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: DB_USERNAME, value: {{ .Values.postgresql.auth.username | quote }} }
- { name: DB_DATABASE_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: DB_HOSTNAME, value: {{ required "externalDatabase.host (or postgresql.enabled)" .Values.externalDatabase.host | quote }} }
- { name: DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: DB_USERNAME, value: {{ .Values.externalDatabase.username | quote }} }
- { name: DB_DATABASE_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- end }}
{{- if .Values.valkey.enabled }}
- { name: REDIS_HOSTNAME, value: {{ printf "%s-valkey" .Release.Name | quote }} }
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
{{- else }}
- { name: REDIS_HOSTNAME, value: {{ required "externalRedis.host (or valkey.enabled)" .Values.externalRedis.host | quote }} }
- { name: REDIS_PORT, value: {{ .Values.externalRedis.port | quote }} }
{{- with .Values.externalRedis.existingSecret }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ . }}, key: {{ $.Values.externalRedis.existingSecretKey }} }
{{- end }}
{{- end }}
{{- if .Values.machineLearning.enabled }}
- { name: IMMICH_MACHINE_LEARNING_URL, value: {{ printf "http://%s-machine-learning:3003" (include "quench-common.fullname" .) | quote }} }
{{- else }}
- { name: IMMICH_MACHINE_LEARNING_ENABLED, value: "false" }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
