{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "glitchtip.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "glitchtip.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "glitchtip.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* GlitchTip settings. PostgreSQL and Valkey passwords come from the subcharts' own Secrets; the URLs splice them in
     by Kubernetes $(VAR) expansion (generated passwords are alphanumeric, URL-safe). */}}
{{- define "glitchtip.env" -}}
- name: SECRET_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "glitchtip.secretName" . }}, key: secret-key }
- { name: GLITCHTIP_DOMAIN, value: {{ tpl .Values.url . | quote }} }
{{- if .Values.postgresql.enabled }}
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
- { name: DATABASE_URL, value: "postgres://{{ .Values.postgresql.auth.username }}:$(DB_PASSWORD)@{{ .Release.Name }}-postgresql:5432/{{ .Values.postgresql.auth.database }}" }
{{- else if .Values.externalDatabase.existingSecret }}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- else }}
{{- fail "set postgresql.enabled, or externalDatabase.existingSecret with a DATABASE_URL" }}
{{- end }}
{{- if .Values.valkey.enabled }}
- name: VALKEY_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
- { name: VALKEY_URL, value: "redis://:$(VALKEY_PASSWORD)@{{ .Release.Name }}-valkey:6379/0" }
{{- else if .Values.externalRedis.existingSecret }}
- name: VALKEY_URL
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} }
{{- else }}
- { name: VALKEY_URL, value: "" }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ tpl (toString $v) $ | quote }} }
{{- end }}
{{- end -}}
