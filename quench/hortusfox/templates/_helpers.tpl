{{/* Every port HortusFox listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "hortusfox.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "hortusfox.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "hortusfox.secretName" -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}

{{/*
Database wiring. The bundled subchart's Service and Secret are both "<release>-mariadb" (its
quench-common.fullname resolves against its own chart name), unless mariadb.auth.existingSecret names
another Secret.
*/}}
{{- define "hortusfox.db.host" -}}
{{- if .Values.mariadb.enabled -}}
{{- printf "%s-mariadb" .Release.Name -}}
{{- else -}}
{{- required "externalDatabase.host is required when mariadb.enabled=false" .Values.externalDatabase.host -}}
{{- end -}}
{{- end -}}

{{- define "hortusfox.db.secretName" -}}
{{- if .Values.mariadb.enabled -}}
{{- .Values.mariadb.auth.existingSecret | default (printf "%s-mariadb" .Release.Name) -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecret -}}
{{- else -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "hortusfox.db.secretKey" -}}
{{- if .Values.mariadb.enabled -}}
{{- if .Values.mariadb.auth.existingSecret -}}{{ .Values.mariadb.auth.existingSecretPasswordKey | default "mariadb-password" }}{{- else -}}mariadb-password{{- end -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecretPasswordKey -}}
{{- else -}}
db-password
{{- end -}}
{{- end -}}

{{/* The workspace, the admin and DB_* for HortusFox. */}}
{{- define "hortusfox.env" -}}
- { name: APP_WORKSPACE, value: {{ .Values.workspace | quote }} }
- { name: APP_LANG, value: {{ .Values.language | quote }} }
- { name: APP_ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- name: APP_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "hortusfox.secretName" . }}, key: admin-password }
- { name: DB_HOST, value: {{ include "hortusfox.db.host" . | quote }} }
- { name: DB_PORT, value: {{ ternary "3306" (toString .Values.externalDatabase.port) .Values.mariadb.enabled | quote }} }
- { name: DB_DATABASE, value: {{ ternary .Values.mariadb.auth.database .Values.externalDatabase.database .Values.mariadb.enabled | quote }} }
- { name: DB_USERNAME, value: {{ ternary .Values.mariadb.auth.username .Values.externalDatabase.user .Values.mariadb.enabled | quote }} }
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "hortusfox.db.secretName" . }}, key: {{ include "hortusfox.db.secretKey" . }} }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
