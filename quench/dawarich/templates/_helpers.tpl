{{- define "dawarich.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* Selector labels for one component (web, sidekiq). */}}
{{- define "dawarich.selectorLabels" -}}
{{ include "quench-common.selectorLabels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* Database: the bundled postgresql subchart, or externalDatabase. */}}
{{- define "dawarich.db.host" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}{{- else -}}{{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host }}{{- end -}}
{{- end -}}
{{- define "dawarich.db.port" -}}
{{- if .Values.postgresql.enabled -}}5432{{- else -}}{{ .Values.externalDatabase.port }}{{- end -}}
{{- end -}}
{{- define "dawarich.db.name" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.database }}{{- else -}}{{ .Values.externalDatabase.database }}{{- end -}}
{{- end -}}
{{- define "dawarich.db.user" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}
{{/* The bundled PostgreSQL creates auth.username as its superuser, with the password
     under postgres-password in its own Secret. */}}
{{- define "dawarich.db.secretName" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecret }}
{{- else -}}{{ include "quench-common.fullname" . }}{{- end -}}
{{- end -}}
{{- define "dawarich.db.secretKey" -}}
{{- if .Values.postgresql.enabled -}}postgres-password
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecretPasswordKey }}
{{- else -}}db-password{{- end -}}
{{- end -}}

{{/* Redis: the bundled valkey subchart (its own Secret, key valkey-password), or externalRedis. */}}
{{- define "dawarich.redis.host" -}}
{{- if .Values.valkey.enabled -}}{{ printf "%s-valkey" .Release.Name }}{{- else -}}{{ required "externalRedis.host is required when valkey.enabled=false" .Values.externalRedis.host }}{{- end -}}
{{- end -}}
{{- define "dawarich.redis.port" -}}
{{- if .Values.valkey.enabled -}}6379{{- else -}}{{ .Values.externalRedis.port }}{{- end -}}
{{- end -}}
{{- define "dawarich.redis.password" -}}
{{- if .Values.valkey.enabled }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ printf "%s-valkey" .Release.Name }}
      key: valkey-password
{{- else if .Values.externalRedis.existingSecret }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.externalRedis.existingSecret }}
      key: {{ .Values.externalRedis.existingSecretPasswordKey }}
{{- else if .Values.externalRedis.password }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "quench-common.fullname" . }}
      key: redis-password
{{- end }}
{{- end -}}

{{- define "dawarich.secretName" -}}
{{- default (include "quench-common.fullname" .) .Values.secrets.existingSecret -}}
{{- end -}}

{{/* Connection environment shared by every container. REDIS_PASSWORD comes first so REDIS_URL can expand it. */}}
{{- define "dawarich.connEnv" -}}
- { name: DATABASE_HOST, value: {{ include "dawarich.db.host" . | quote }} }
- { name: DATABASE_PORT, value: {{ include "dawarich.db.port" . | quote }} }
- { name: DATABASE_NAME, value: {{ include "dawarich.db.name" . | quote }} }
- { name: DATABASE_USERNAME, value: {{ include "dawarich.db.user" . | quote }} }
- name: DATABASE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "dawarich.db.secretName" . }}
      key: {{ include "dawarich.db.secretKey" . }}
{{- include "dawarich.redis.password" . }}
{{- $auth := ternary ":$(REDIS_PASSWORD)@" "" (or .Values.valkey.enabled (not (empty .Values.externalRedis.existingSecret)) (not (empty .Values.externalRedis.password))) }}
- { name: REDIS_URL, value: {{ printf "redis://%s%s:%s" $auth (include "dawarich.redis.host" .) (include "dawarich.redis.port" .) | quote }} }
{{- end -}}

{{/* Rails environment for web and sidekiq. */}}
{{- define "dawarich.railsEnv" -}}
{{ include "dawarich.connEnv" . }}
- { name: APPLICATION_HOSTS, value: {{ join "," (concat (list "localhost" "127.0.0.1") .Values.hosts) | quote }} }
- { name: APPLICATION_PROTOCOL, value: {{ .Values.protocol | quote }} }
- { name: TIME_ZONE, value: {{ .Values.timezone | quote }} }
- { name: ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
{{- $s := include "dawarich.secretName" . }}
- name: SECRET_KEY_BASE
  valueFrom:
    secretKeyRef:
      name: {{ $s }}
      key: secret-key-base
- name: ADMIN_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $s }}
      key: admin-password
{{- with .Values.extraEnvVars }}
{{ toYaml . }}
{{- end }}
{{- end -}}
