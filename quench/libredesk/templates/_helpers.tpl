{{- define "libredesk.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{- define "libredesk.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Database resolution: the bundled postgresql subchart, or externalDatabase. */}}
{{- define "libredesk.db.host" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}{{- else -}}{{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host }}{{- end -}}
{{- end -}}
{{- define "libredesk.db.port" -}}
{{- if .Values.postgresql.enabled -}}5432{{- else -}}{{ .Values.externalDatabase.port }}{{- end -}}
{{- end -}}
{{- define "libredesk.db.name" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.database }}{{- else -}}{{ .Values.externalDatabase.database }}{{- end -}}
{{- end -}}
{{- define "libredesk.db.user" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}
{{/* The bundled PostgreSQL creates auth.username as its superuser, with the
     password under postgres-password in its own Secret. */}}
{{- define "libredesk.db.secretName" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecret }}
{{- else -}}{{ include "quench-common.fullname" . }}{{- end -}}
{{- end -}}
{{- define "libredesk.db.secretKey" -}}
{{- if .Values.postgresql.enabled -}}postgres-password
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecretPasswordKey }}
{{- else -}}db-password{{- end -}}
{{- end -}}

{{- define "libredesk.adminSecretName" -}}
{{- default (include "quench-common.fullname" .) .Values.admin.existingSecret -}}
{{- end -}}

{{/* Database, Valkey and key for the install/upgrade init containers and the server. */}}
{{- define "libredesk.env" -}}
- { name: LIBREDESK_DB__HOST, value: {{ include "libredesk.db.host" . | quote }} }
- { name: LIBREDESK_DB__PORT, value: {{ include "libredesk.db.port" . | quote }} }
- { name: LIBREDESK_DB__USER, value: {{ include "libredesk.db.user" . | quote }} }
- { name: LIBREDESK_DB__DATABASE, value: {{ include "libredesk.db.name" . | quote }} }
- { name: LIBREDESK_DB__SSL_MODE, value: {{ .Values.externalDatabase.sslMode | quote }} }
- name: LIBREDESK_DB__PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "libredesk.db.secretName" . }}
      key: {{ include "libredesk.db.secretKey" . }}
{{- if .Values.valkey.enabled }}
- { name: LIBREDESK_REDIS__ADDRESS, value: "{{ .Release.Name }}-valkey:6379" }
- name: LIBREDESK_REDIS__PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
{{- else }}
- name: LIBREDESK_REDIS__URL
  valueFrom:
    secretKeyRef: { name: {{ required "externalRedis.existingSecret is required when valkey.enabled=false" .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} }
{{- end }}
- name: LIBREDESK_APP__ENCRYPTION_KEY
  valueFrom:
    secretKeyRef: { name: {{ default (include "quench-common.fullname" .) .Values.encryptionKey.existingSecret }}, key: {{ .Values.encryptionKey.existingSecretKey }} }
- { name: LIBREDESK_APP__SERVER__CLIENT_IP_HEADER, value: {{ .Values.clientIPHeader | quote }} }
{{- end -}}
