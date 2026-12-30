{{/* The web port: granian on 8080 (plain HTTP: terminate TLS at an Ingress and set site.https). */}}
{{- define "weblate.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "weblate.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Settings shared by every Weblate container, under upstream's own variable names. */}}
{{- define "weblate.env" -}}
{{- $s := include "weblate.secretName" . -}}
{{- if .Values.postgresql.enabled }}
- { name: POSTGRES_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: POSTGRES_PORT, value: "5432" }
- { name: POSTGRES_DB, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: POSTGRES_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: POSTGRES_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host | quote }} }
- { name: POSTGRES_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: POSTGRES_DB, value: {{ .Values.externalDatabase.database | quote }} }
- { name: POSTGRES_USER, value: {{ .Values.externalDatabase.username | quote }} }
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- end }}
{{- if .Values.valkey.enabled }}
- { name: REDIS_HOST, value: {{ printf "%s-valkey" .Release.Name | quote }} }
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
{{- else }}
- { name: REDIS_HOST, value: {{ required "externalRedis.host is required when valkey.enabled=false" .Values.externalRedis.host | quote }} }
- { name: REDIS_PORT, value: {{ .Values.externalRedis.port | quote }} }
- { name: REDIS_TLS, value: {{ ternary "1" "0" .Values.externalRedis.ssl | quote }} }
{{- with .Values.externalRedis.existingSecret }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ . }}, key: {{ $.Values.externalRedis.existingSecretPasswordKey }} }
{{- end }}
{{- end }}
- name: WEBLATE_SECRET_KEY
  valueFrom:
    secretKeyRef: { name: {{ $s }}, key: secret-key }
- { name: WEBLATE_SITE_DOMAIN, value: {{ .Values.site.domain | quote }} }
- { name: WEBLATE_SITE_TITLE, value: {{ .Values.site.title | quote }} }
- { name: WEBLATE_ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- { name: WEBLATE_REGISTRATION_OPEN, value: {{ ternary "1" "0" .Values.registrationOpen | quote }} }
{{- if .Values.site.https }}
- { name: WEBLATE_ENABLE_HTTPS, value: "1" }
- { name: WEBLATE_SECURE_PROXY_SSL_HEADER, value: "HTTP_X_FORWARDED_PROTO,https" }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}

{{- define "weblate.mounts" -}}
- { name: tmp, mountPath: /tmp }
- { name: data, mountPath: /app/data }
- { name: cache, mountPath: /app/cache }
{{- if .Values.extraConfig }}
- { name: extra-config, mountPath: /app/data/settings-override.py, subPath: extra.py, readOnly: true }
{{- end }}
{{- end -}}

{{- define "weblate.volumes" -}}
- { name: tmp, emptyDir: {} }
- { name: cache, emptyDir: {} }
- name: data
  {{- if .Values.persistence.enabled }}
  persistentVolumeClaim: { claimName: {{ .Values.persistence.existingClaim | default (include "quench-common.fullname" .) }} }
  {{- else }}
  emptyDir: {}
  {{- end }}
{{- if .Values.extraConfig }}
- name: extra-config
  configMap: { name: {{ include "quench-common.fullname" . }}-extra }
{{- end }}
{{- end -}}

{{- define "weblate.checksum" -}}
{{- toJson (list (include "weblate.env" .) .Values.extraConfig) | sha256sum -}}
{{- end -}}
