{{/* Every port the Service offers, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "penpot.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The feature flags, the same for both parts. The admin console is a separate service that this chart does not have.
     Penpot reads the list as a set, without an order: with enable-x and disable-x in it, either can win. So one of ours
     goes when .Values.flags names the same feature. */}}
{{- define "penpot.flags" -}}
{{- $f := list "disable-admin-console" "enable-login-with-password" -}}
{{- $f = append $f (ternary "enable-registration" "disable-registration" .Values.registration.enabled) -}}
{{- if .Values.smtp.enabled }}{{ $f = concat $f (list "enable-smtp" "enable-email-verification") }}{{ else }}{{ $f = append $f "disable-email-verification" }}{{ end -}}
{{- if hasPrefix "http://" (tpl .Values.publicURL .) }}{{ $f = append $f "disable-secure-session-cookies" }}{{ end -}}
{{- $own := list -}}
{{- range .Values.flags }}{{ $own = append $own (. | trimPrefix "enable-" | trimPrefix "disable-") }}{{ end -}}
{{- $out := list -}}
{{- range $f }}{{ if not (has (. | trimPrefix "enable-" | trimPrefix "disable-") $own) }}{{ $out = append $out . }}{{ end }}{{ end -}}
{{- concat $out .Values.flags | join " " -}}
{{- end -}}

{{/* What both parts read. */}}
{{- define "penpot.sharedEnv" -}}
- { name: PENPOT_FLAGS, value: {{ include "penpot.flags" . | quote }} }
- { name: PENPOT_PUBLIC_URI, value: {{ tpl .Values.publicURL . | quote }} }
{{- end -}}

{{/* The backend. The passwords come from the Secrets of the subcharts; the Redis address takes one in by Kubernetes
     $(VAR) expansion (generated passwords are alphanumeric, URL-safe). */}}
{{- define "penpot.env" -}}
{{ include "penpot.sharedEnv" . }}
- { name: JAVA_TOOL_OPTIONS, value: "-XX:MaxRAMPercentage=60" }
- { name: PENPOT_TELEMETRY_ENABLED, value: "false" }
- name: PENPOT_SECRET_KEY
  valueFrom:
    secretKeyRef: { name: {{ .Values.secret.existingSecret | default (include "quench-common.fullname" .) }}, key: secret-key }
{{- if .Values.postgresql.enabled }}
- { name: PENPOT_DATABASE_URI, value: "postgresql://{{ .Release.Name }}-postgresql:5432/{{ .Values.postgresql.auth.database }}" }
- { name: PENPOT_DATABASE_USERNAME, value: {{ .Values.postgresql.auth.username | quote }} }
- name: PENPOT_DATABASE_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
{{- with .Values.externalDatabase }}
- { name: PENPOT_DATABASE_URI, value: "postgresql://{{ required "set postgresql.enabled, or externalDatabase.host" .host }}:{{ .port }}/{{ .database }}" }
- { name: PENPOT_DATABASE_USERNAME, value: {{ .username | quote }} }
- name: PENPOT_DATABASE_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret" .existingSecret }}, key: {{ .existingSecretKey }} }
{{- end }}
{{- end }}
{{- if .Values.valkey.enabled }}
- name: VALKEY_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
- { name: PENPOT_REDIS_URI, value: "redis://:$(VALKEY_PASSWORD)@{{ .Release.Name }}-valkey:6379/0" }
{{- else }}
- name: PENPOT_REDIS_URI
  valueFrom:
    secretKeyRef: { name: {{ required "set valkey.enabled, or externalRedis.existingSecret" .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} }
{{- end }}
{{- with .Values.smtp }}
{{- if .enabled }}
- { name: PENPOT_SMTP_HOST, value: {{ required "smtp.host" .host | quote }} }
- { name: PENPOT_SMTP_PORT, value: {{ .port | quote }} }
- { name: PENPOT_SMTP_TLS, value: {{ .tls | quote }} }
- { name: PENPOT_SMTP_SSL, value: {{ .ssl | quote }} }
- { name: PENPOT_SMTP_DEFAULT_FROM, value: {{ required "smtp.from" .from | quote }} }
- { name: PENPOT_SMTP_DEFAULT_REPLY_TO, value: {{ .from | quote }} }
{{- with .username }}
- { name: PENPOT_SMTP_USERNAME, value: {{ . | quote }} }
{{- end }}
{{- if .existingSecret }}
- name: PENPOT_SMTP_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ .existingSecret }}, key: {{ .existingSecretKey }} }
{{- end }}
{{- end }}
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
