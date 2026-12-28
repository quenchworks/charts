{{/* ServiceAccount name for the fider pod. */}}
{{- define "fider.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "quench-common.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
Hostname of the database. With the bundled subchart the Service is named
"<release>-postgresql" (the subchart reuses quench-common.fullname with chart
name "postgresql"); otherwise it is the externally provided host.
*/}}
{{- define "fider.dbHost" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else -}}
{{- required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host -}}
{{- end -}}
{{- end -}}

{{/* Full DATABASE_URL connection string. */}}
{{- define "fider.databaseURL" -}}
{{- if .Values.postgresql.enabled -}}
{{- $user := .Values.postgresql.auth.username -}}
{{- $pass := .Values.postgresql.auth.password -}}
{{- $db := .Values.postgresql.auth.database -}}
{{- printf "postgres://%s:%s@%s:5432/%s?sslmode=disable" (urlquery $user) (urlquery $pass) (include "fider.dbHost" .) $db -}}
{{- else -}}
{{- $user := .Values.externalDatabase.user -}}
{{- $pass := .Values.externalDatabase.password -}}
{{- $db := .Values.externalDatabase.database -}}
{{- $port := .Values.externalDatabase.port | toString -}}
{{- printf "postgres://%s:%s@%s:%s/%s?sslmode=%s" (urlquery $user) (urlquery $pass) (include "fider.dbHost" .) $port $db .Values.externalDatabase.sslmode -}}
{{- end -}}
{{- end -}}

{{/* Secret + key holding the DATABASE_URL consumed by the pod. */}}
{{- define "fider.dbSecretName" -}}
{{- if and (not .Values.postgresql.enabled) .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecret -}}
{{- else -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "fider.dbURLKey" -}}
{{- if and (not .Values.postgresql.enabled) .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecretURLKey -}}
{{- else -}}
database-url
{{- end -}}
{{- end -}}

{{/* Session key: explicit value, else the persisted one, else a fresh random one. */}}
{{- define "fider.jwtSecret" -}}
{{- $existing := lookup "v1" "Secret" .Release.Namespace (include "quench-common.fullname" .) -}}
{{- if .Values.jwtSecret.value -}}
{{- .Values.jwtSecret.value -}}
{{- else if and $existing (index (default dict $existing.data) "jwt-secret") -}}
{{- index $existing.data "jwt-secret" | b64dec -}}
{{- else -}}
{{- randAlphaNum 64 -}}
{{- end -}}
{{- end -}}

{{/* Environment shared by the migration and the server: Fider checks all of it in both. */}}
{{- define "fider.env" -}}
{{- include "fider.dbEnv" . | trim }}
- name: JWT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ .Values.jwtSecret.existingSecret | default (include "quench-common.fullname" .) }}
      key: {{ ternary .Values.jwtSecret.existingSecretKey "jwt-secret" (ne .Values.jwtSecret.existingSecret "") }}
- name: BASE_URL
  value: {{ .Values.baseURL | quote }}
- name: PORT
  value: {{ .Values.containerPort | quote }}
- name: LOCALE
  value: {{ .Values.locale | quote }}
- name: SIGNUP_DISABLED
  value: {{ .Values.signUpDisabled | quote }}
- name: EMAIL
  value: smtp
- name: EMAIL_NOREPLY
  value: {{ .Values.smtp.from | quote }}
- name: EMAIL_SMTP_HOST
  # Fider refuses to start without a host; nothing listens on this one
  value: {{ .Values.smtp.host | default "127.0.0.1" | quote }}
- name: EMAIL_SMTP_PORT
  value: {{ .Values.smtp.port | quote }}
- name: EMAIL_SMTP_ENABLE_STARTTLS
  value: {{ .Values.smtp.startTLS | quote }}
- name: EMAIL_SMTP_ENABLE_IMPLICIT_TLS
  value: {{ .Values.smtp.implicitTLS | quote }}
{{- if .Values.smtp.username }}
- name: EMAIL_SMTP_USERNAME
  value: {{ .Values.smtp.username | quote }}
- name: EMAIL_SMTP_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.smtp.existingSecret | default (include "quench-common.fullname" .) }}
      key: {{ ternary .Values.smtp.existingSecretKey "smtp-password" (ne .Values.smtp.existingSecret "") }}
{{- end }}
{{- include "quench-common.extraEnvVars" . | nindent 0 }}
{{- end -}}

{{/* The connection to the database, as the app reads it. */}}
{{- define "fider.dbEnv" -}}
{{- if and .Values.postgresql.enabled (not .Values.postgresql.auth.password) }}
# the password that the bundled PostgreSQL generated
- name: BUNDLED_DB_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ printf "%s-postgresql" .Release.Name }}
      key: postgres-password
- name: DATABASE_URL
  value: {{ printf "postgres://%s:$(BUNDLED_DB_PASSWORD)@%s:5432/%s?sslmode=disable" (urlquery .Values.postgresql.auth.username) (include "fider.dbHost" .) .Values.postgresql.auth.database | quote }}
{{- else }}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "fider.dbSecretName" . }}
      key: {{ include "fider.dbURLKey" . }}
{{- end }}
{{- end -}}
