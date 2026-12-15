{{/* Every port the pod listens on, as {name, port, protocol}: container and NetworkPolicy.
     https is the TLS sidecar, only with tls.enabled. */}}
{{- define "passbolt.ports" -}}
{{- $p := list (dict "name" "http" "port" 8080 "protocol" "TCP") -}}
{{- if include "quench-common.tls.enabled" . }}{{ $p = append $p (dict "name" "https" "port" 8443 "protocol" "TCP") }}{{ end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "passbolt.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/*
Database wiring. The bundled subchart's Service and Secret are both "<release>-mariadb"
(its quench-common.fullname resolves against its own chart name), unless
mariadb.auth.existingSecret names another Secret.
*/}}
{{- define "passbolt.db.host" -}}
{{- if .Values.mariadb.enabled -}}
{{- printf "%s-mariadb" .Release.Name -}}
{{- else -}}
{{- required "externalDatabase.host is required when mariadb.enabled=false" .Values.externalDatabase.host -}}
{{- end -}}
{{- end -}}

{{- define "passbolt.db.port" -}}
{{- if .Values.mariadb.enabled -}}3306{{- else -}}{{ .Values.externalDatabase.port }}{{- end -}}
{{- end -}}

{{- define "passbolt.db.name" -}}
{{- if .Values.mariadb.enabled -}}{{ required "mariadb.auth.database is required" .Values.mariadb.auth.database }}{{- else -}}{{ .Values.externalDatabase.database }}{{- end -}}
{{- end -}}

{{- define "passbolt.db.user" -}}
{{- if .Values.mariadb.enabled -}}{{ required "mariadb.auth.username is required" .Values.mariadb.auth.username }}{{- else -}}{{ .Values.externalDatabase.user }}{{- end -}}
{{- end -}}

{{- define "passbolt.db.secretName" -}}
{{- if .Values.mariadb.enabled -}}
{{- .Values.mariadb.auth.existingSecret | default (printf "%s-mariadb" .Release.Name) -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecret -}}
{{- else -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "passbolt.db.secretKey" -}}
{{- if .Values.mariadb.enabled -}}
{{- if .Values.mariadb.auth.existingSecret -}}{{ .Values.mariadb.auth.existingSecretPasswordKey | default "mariadb-password" }}{{- else -}}mariadb-password{{- end -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecretPasswordKey -}}
{{- else -}}
db-password
{{- end -}}
{{- end -}}

{{/* DATASOURCES_DEFAULT_* for Passbolt (and the prepare init container's connection check). */}}
{{- define "passbolt.dbEnv" -}}
- { name: DATASOURCES_DEFAULT_HOST, value: {{ include "passbolt.db.host" . | quote }} }
- { name: DATASOURCES_DEFAULT_PORT, value: {{ include "passbolt.db.port" . | quote }} }
- { name: DATASOURCES_DEFAULT_DATABASE, value: {{ include "passbolt.db.name" . | quote }} }
- { name: DATASOURCES_DEFAULT_USERNAME, value: {{ include "passbolt.db.user" . | quote }} }
- name: DATASOURCES_DEFAULT_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ include "passbolt.db.secretName" . }}, key: {{ include "passbolt.db.secretKey" . }} } }
{{- end -}}
