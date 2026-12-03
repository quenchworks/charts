{{- define "sonarqube.db.url" -}}
{{- if .Values.postgresql.enabled -}}
jdbc:postgresql://{{ .Release.Name }}-postgresql:5432/{{ .Values.postgresql.auth.database }}
{{- else -}}
{{- required "externalDatabase.url is required when postgresql.enabled=false" .Values.externalDatabase.url -}}
{{- end -}}
{{- end -}}
{{- define "sonarqube.db.user" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}
{{- define "sonarqube.db.secret" -}}
{{- if .Values.postgresql.enabled -}}{{ .Release.Name }}-postgresql{{- else -}}{{ required "externalDatabase.existingSecret is required when postgresql.enabled=false" .Values.externalDatabase.existingSecret }}{{- end -}}
{{- end -}}
{{- define "sonarqube.db.secretKey" -}}
{{- if .Values.postgresql.enabled -}}postgres-password{{- else -}}{{ .Values.externalDatabase.existingSecretPasswordKey }}{{- end -}}
{{- end -}}
{{/* host:port for the wait-for-db initContainer */}}
{{- define "sonarqube.db.hostport" -}}
{{- $u := include "sonarqube.db.url" . | trimPrefix "jdbc:postgresql://" -}}
{{- $hp := regexReplaceAll "/.*$" $u "" -}}
{{- if contains ":" $hp }}{{ $hp }}{{ else }}{{ $hp }}:5432{{ end -}}
{{- end -}}
{{- define "sonarqube.adminSecret" -}}{{ include "quench-common.fullname" . }}-admin{{- end -}}
