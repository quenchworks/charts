{{/* ServiceAccount name for the rundeck pod. */}}
{{- define "rundeck.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "quench-common.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "rundeck.pvcName" -}}
{{- .Values.persistence.existingClaim | default (printf "%s-data" (include "quench-common.fullname" .)) -}}
{{- end -}}

{{/* The database in use: the bundled one or externalDatabase, with the same keys. */}}
{{- define "rundeck.db" -}}
{{- if .Values.postgresql.enabled -}}
{{- $a := .Values.postgresql.auth -}}
{{- dict "host" (printf "%s-postgresql" .Release.Name) "port" 5432 "user" $a.username "database" $a.database "sslmode" "disable" "password" (required "postgresql.auth.password is required" $a.password) "secret" (include "quench-common.fullname" .) "key" "database-password" | toJson -}}
{{- else -}}
{{- $e := .Values.externalDatabase -}}
{{- dict "host" (required "externalDatabase.host is required when postgresql.enabled=false" $e.host) "port" $e.port "user" $e.user "database" $e.database "sslmode" $e.sslmode "password" $e.password "secret" ($e.existingSecret | default (include "quench-common.fullname" .)) "key" (ternary $e.existingSecretKey "database-password" (ne $e.existingSecret "")) | toJson -}}
{{- end -}}
{{- end -}}

{{/* Admin password: explicit value, else the persisted one, else a fresh random one. */}}
{{- define "rundeck.adminPassword" -}}
{{- $existing := lookup "v1" "Secret" .Release.Namespace (include "quench-common.fullname" .) -}}
{{- if .Values.admin.password -}}
{{- .Values.admin.password -}}
{{- else if and $existing (index (default dict $existing.data) "admin-password") -}}
{{- index $existing.data "admin-password" | b64dec -}}
{{- else -}}
{{- randAlphaNum 24 -}}
{{- end -}}
{{- end -}}
