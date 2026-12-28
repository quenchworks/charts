{{- define "dtrack.api" -}}{{ include "quench-common.fullname" . }}-api{{- end -}}
{{- define "dtrack.frontend" -}}{{ include "quench-common.fullname" . }}{{- end -}}

{{/* The bundled PostgreSQL's name: its fullnameOverride when set (a stack that bundles two
     PostgreSQL subcharts in one release renames one), else the subchart default. */}}
{{- define "dtrack.db.name" -}}
{{- .Values.postgresql.fullnameOverride | default (printf "%s-postgresql" .Release.Name) -}}
{{- end -}}

{{- define "dtrack.db.url" -}}
{{- if .Values.postgresql.enabled -}}
jdbc:postgresql://{{ include "dtrack.db.name" . }}:5432/{{ .Values.postgresql.auth.database }}
{{- else -}}
{{- required "externalDatabase.url is required when postgresql.enabled=false" .Values.externalDatabase.url -}}
{{- end -}}
{{- end -}}
{{- define "dtrack.db.user" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}
{{- define "dtrack.db.secret" -}}
{{- if .Values.postgresql.enabled -}}{{ include "dtrack.db.name" . }}{{- else -}}{{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}{{- end -}}
{{- end -}}
{{- define "dtrack.db.secretKey" -}}
{{- if .Values.postgresql.enabled -}}postgres-password{{- else -}}{{ .Values.externalDatabase.existingSecretPasswordKey }}{{- end -}}
{{- end -}}
{{/* host:port for the wait-for-db initContainer */}}
{{- define "dtrack.db.hostport" -}}
{{- $u := include "dtrack.db.url" . | trimPrefix "jdbc:postgresql://" -}}
{{- $hp := regexReplaceAll "/.*$" $u "" -}}
{{- if contains ":" $hp }}{{ $hp }}{{ else }}{{ $hp }}:5432{{ end -}}
{{- end -}}

{{- define "dtrack.adminSecret" -}}
{{- .Values.admin.existingSecret | default (printf "%s-admin" (include "quench-common.fullname" .)) -}}
{{- end -}}
