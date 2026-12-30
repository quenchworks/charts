{{/* The web port: Caddy on 8080, in front of gunicorn (plain HTTP: terminate TLS at an Ingress). */}}
{{- define "inventree.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "inventree.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Settings shared by every InvenTree container, under upstream's own variable names. */}}
{{- define "inventree.env" -}}
{{- $s := include "inventree.secretName" . -}}
- { name: INVENTREE_SITE_URL, value: {{ .Values.site.url | trimSuffix "/" | quote }} }
{{- if hasPrefix "https://" .Values.site.url }}
- { name: INVENTREE_USE_X_FORWARDED_PROTO, value: "true" }
- { name: INVENTREE_SESSION_COOKIE_SECURE, value: "true" }
{{- end }}
- { name: INVENTREE_DB_ENGINE, value: postgresql }
{{- if .Values.postgresql.enabled }}
- { name: INVENTREE_DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: INVENTREE_DB_PORT, value: "5432" }
- { name: INVENTREE_DB_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- { name: INVENTREE_DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- name: INVENTREE_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: INVENTREE_DB_HOST, value: {{ required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host | quote }} }
- { name: INVENTREE_DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: INVENTREE_DB_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- { name: INVENTREE_DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
- name: INVENTREE_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- end }}
{{- if .Values.valkey.enabled }}
- { name: INVENTREE_CACHE_ENABLED, value: "true" }
- { name: INVENTREE_CACHE_HOST, value: {{ printf "%s-valkey" .Release.Name | quote }} }
- name: INVENTREE_CACHE_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
{{- else if .Values.externalRedis.host }}
- { name: INVENTREE_CACHE_ENABLED, value: "true" }
- { name: INVENTREE_CACHE_HOST, value: {{ .Values.externalRedis.host | quote }} }
- { name: INVENTREE_CACHE_PORT, value: {{ .Values.externalRedis.port | quote }} }
{{- with .Values.externalRedis.existingSecret }}
- name: INVENTREE_CACHE_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ . }}, key: {{ $.Values.externalRedis.existingSecretPasswordKey }} }
{{- end }}
{{- end }}
- name: INVENTREE_SECRET_KEY
  valueFrom:
    secretKeyRef: { name: {{ $s }}, key: secret-key }
- { name: INVENTREE_PLUGINS_ENABLED, value: {{ .Values.plugins.enabled | quote }} }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}

{{- define "inventree.mounts" -}}
- { name: tmp, mountPath: /tmp }
- { name: data, mountPath: /app/data }
{{- end -}}

{{- define "inventree.volumes" -}}
- { name: tmp, emptyDir: {} }
- name: data
  {{- if .Values.persistence.enabled }}
  persistentVolumeClaim: { claimName: {{ .Values.persistence.existingClaim | default (include "quench-common.fullname" .) }} }
  {{- else }}
  emptyDir: {}
  {{- end }}
{{- end -}}

{{- define "inventree.checksum" -}}
{{- toJson (list (include "inventree.env" .) .Values.proxy.maxBodySize) | sha256sum -}}
{{- end -}}
