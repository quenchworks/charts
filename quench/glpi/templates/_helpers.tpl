{{/* Every port GLPI listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "glpi.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "glpi.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "glpi.url" -}}
{{- .Values.siteUrl | default (printf "%s://localhost:8080" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true"))) -}}
{{- end -}}

{{/* The bundled MariaDB's Service and Secret are both "<release>-mariadb". */}}
{{- define "glpi.dbPassword" -}}
{{- if .Values.mariadb.enabled -}}
{ name: {{ .Values.mariadb.auth.existingSecret | default (printf "%s-mariadb" .Release.Name) }}, key: {{ and .Values.mariadb.auth.existingSecret .Values.mariadb.auth.existingSecretPasswordKey | default "mariadb-password" }} }
{{- else if .Values.externalDatabase.existingSecret -}}
{ name: {{ .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretPasswordKey }} }
{{- else -}}
{ name: {{ include "quench-common.fullname" . }}, key: db-password }
{{- end -}}
{{- end -}}

{{- define "glpi.env" -}}
{{- if .Values.mariadb.enabled }}
- { name: GLPI_DB_HOST, value: {{ printf "%s-mariadb" .Release.Name | quote }} }
- { name: GLPI_DB_NAME, value: {{ .Values.mariadb.auth.database | quote }} }
- { name: GLPI_DB_USER, value: {{ .Values.mariadb.auth.username | quote }} }
{{- else }}
{{- with .Values.externalDatabase }}
- { name: GLPI_DB_HOST, value: {{ required "externalDatabase.host is required when mariadb.enabled=false" .host | quote }} }
- { name: GLPI_DB_PORT, value: {{ .port | quote }} }
- { name: GLPI_DB_NAME, value: {{ .database | quote }} }
- { name: GLPI_DB_USER, value: {{ .username | quote }} }
- { name: GLPI_DB_SSL, value: {{ .tls | quote }} }
{{- end }}
{{- end }}
- name: GLPI_DB_PASSWORD
  valueFrom:
    secretKeyRef: {{ include "glpi.dbPassword" . }}
- name: GLPI_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
- { name: GLPI_LANGUAGE, value: {{ .Values.language | quote }} }
{{- with .Values.siteUrl }}
- { name: GLPI_URL_BASE, value: {{ . | quote }} }
{{- end }}
{{- with .Values.trustedProxies }}
- { name: GLPI_TRUSTED_PROXIES, value: {{ join "," . | quote }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
