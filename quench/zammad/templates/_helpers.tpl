{{- define "zammad.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* Not empty when the chart has something to set up in Zammad. */}}
{{- define "zammad.setup" -}}
{{- if or .Values.admin.email .Values.settings -}}true{{- end -}}
{{- end -}}

{{/* Database: the bundled postgresql subchart, or externalDatabase. */}}
{{- define "zammad.db.host" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}{{- else -}}{{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host }}{{- end -}}
{{- end -}}
{{- define "zammad.db.port" -}}
{{- if .Values.postgresql.enabled -}}5432{{- else -}}{{ .Values.externalDatabase.port }}{{- end -}}
{{- end -}}
{{- define "zammad.db.name" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.database }}{{- else -}}{{ .Values.externalDatabase.database }}{{- end -}}
{{- end -}}
{{- define "zammad.db.user" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}
{{/* The bundled PostgreSQL creates auth.username as its superuser, with the password
     under postgres-password in its own Secret. */}}
{{- define "zammad.db.secretName" -}}
{{- if .Values.postgresql.enabled -}}{{ printf "%s-postgresql" .Release.Name }}
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecret }}
{{- else -}}{{ include "quench-common.fullname" . }}{{- end -}}
{{- end -}}
{{- define "zammad.db.secretKey" -}}
{{- if .Values.postgresql.enabled -}}postgres-password
{{- else if .Values.externalDatabase.existingSecret -}}{{ .Values.externalDatabase.existingSecretPasswordKey }}
{{- else -}}db-password{{- end -}}
{{- end -}}

{{/* Redis: the bundled valkey subchart (its own Secret, key valkey-password), or externalRedis. */}}
{{- define "zammad.redis.host" -}}
{{- if .Values.valkey.enabled -}}{{ printf "%s-valkey" .Release.Name }}{{- else -}}{{ required "externalRedis.host is required when valkey.enabled=false" .Values.externalRedis.host }}{{- end -}}
{{- end -}}
{{- define "zammad.redis.port" -}}
{{- if .Values.valkey.enabled -}}6379{{- else -}}{{ .Values.externalRedis.port }}{{- end -}}
{{- end -}}
{{- define "zammad.redis.password" -}}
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

{{/* Environment every Zammad process gets: upstream's variables for PostgreSQL, Redis,
     Elasticsearch and the in-pod addresses nginx proxies to. REDIS_URL expands
     $(REDIS_PASSWORD), which must come first. */}}
{{- define "zammad.env" -}}
- { name: POSTGRESQL_HOST, value: {{ include "zammad.db.host" . | quote }} }
- { name: POSTGRESQL_PORT, value: {{ include "zammad.db.port" . | quote }} }
- { name: POSTGRESQL_DB, value: {{ include "zammad.db.name" . | quote }} }
- { name: POSTGRESQL_USER, value: {{ include "zammad.db.user" . | quote }} }
- name: POSTGRESQL_PASS
  valueFrom:
    secretKeyRef:
      name: {{ include "zammad.db.secretName" . }}
      key: {{ include "zammad.db.secretKey" . }}
- { name: POSTGRESQL_DB_CREATE, value: "false" }
{{- include "zammad.redis.password" . }}
{{- if or .Values.valkey.enabled .Values.externalRedis.existingSecret .Values.externalRedis.password }}
- { name: REDIS_URL, value: "redis://:$(REDIS_PASSWORD)@{{ include "zammad.redis.host" . }}:{{ include "zammad.redis.port" . }}" }
{{- else }}
- { name: REDIS_URL, value: "redis://{{ include "zammad.redis.host" . }}:{{ include "zammad.redis.port" . }}" }
{{- end }}
- { name: ELASTICSEARCH_ENABLED, value: {{ .Values.elasticsearch.enabled | quote }} }
{{- if .Values.elasticsearch.enabled }}
- { name: ELASTICSEARCH_SCHEMA, value: {{ .Values.elasticsearch.schema | quote }} }
- { name: ELASTICSEARCH_HOST, value: {{ required "elasticsearch.host is required when elasticsearch.enabled=true" .Values.elasticsearch.host | quote }} }
- { name: ELASTICSEARCH_PORT, value: {{ .Values.elasticsearch.port | quote }} }
{{- end }}
- { name: ZAMMAD_RAILSSERVER_HOST, value: "127.0.0.1" }
- { name: ZAMMAD_WEBSOCKET_HOST, value: "127.0.0.1" }
- { name: NGINX_CLIENT_MAX_BODY_SIZE, value: {{ .Values.nginx.clientMaxBodySize | quote }} }
{{- if .Values.caCertificates.existingSecret }}
- { name: SSL_CERT_FILE, value: /tmp/ca-bundle.crt }
{{- end }}
{{- with .Values.extraEnvVars }}
{{ toYaml . }}
{{- end }}
{{- end -}}
