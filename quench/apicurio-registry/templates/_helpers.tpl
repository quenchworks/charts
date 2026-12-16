{{- define "apicurio-registry.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{- define "apicurio-registry.validate" -}}
{{- if not (has .Values.storage (list "h2" "postgresql")) -}}
{{- fail (printf "storage must be h2 or postgresql, got %q" .Values.storage) -}}
{{- end -}}
{{- if and (eq .Values.storage "postgresql") (not .Values.postgresql.enabled) (or (not .Values.externalDatabase.url) (not .Values.externalDatabase.existingSecret)) -}}
{{- fail "storage=postgresql needs postgresql.enabled=true, or externalDatabase.url and externalDatabase.existingSecret" -}}
{{- end -}}
{{- end -}}

{{/* With the bundled PostgreSQL the password comes from the subchart Secret, so an install never
renders two different generated passwords. */}}
{{- define "apicurio-registry.dbEnv" -}}
{{- if eq .Values.storage "postgresql" }}
- name: APICURIO_STORAGE_SQL_KIND
  value: postgresql
{{- if .Values.postgresql.enabled }}
- name: APICURIO_DATASOURCE_URL
  value: {{ printf "jdbc:postgresql://%s-postgresql:5432/%s" .Release.Name .Values.postgresql.auth.database | quote }}
- name: APICURIO_DATASOURCE_USERNAME
  value: {{ .Values.postgresql.auth.username | quote }}
- name: APICURIO_DATASOURCE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ default (printf "%s-postgresql" .Release.Name) .Values.postgresql.auth.existingSecret }}
      key: {{ default "postgres-password" .Values.postgresql.auth.existingSecretPasswordKey }}
{{- else }}
- name: APICURIO_DATASOURCE_URL
  value: {{ .Values.externalDatabase.url | quote }}
- name: APICURIO_DATASOURCE_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ .Values.externalDatabase.existingSecret }}
      key: {{ .Values.externalDatabase.usernameKey }}
- name: APICURIO_DATASOURCE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.externalDatabase.existingSecret }}
      key: {{ .Values.externalDatabase.passwordKey }}
{{- end }}
{{- end }}
{{- end -}}
