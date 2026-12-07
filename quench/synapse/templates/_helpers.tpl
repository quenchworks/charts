{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "synapse.ports" -}}
{{- $p := list (dict "name" "http" "port" 8008 "servicePort" (int .Values.service.port) "protocol" "TCP") -}}
{{- if .Values.metrics.enabled -}}
{{- $p = append $p (dict "name" "metrics" "port" (int .Values.metrics.port) "servicePort" (int .Values.metrics.port) "protocol" "TCP") -}}
{{- end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "synapse.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "synapse.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Synapse's settings for the image's start command. The PostgreSQL password comes from the subchart's own Secret. */}}
{{- define "synapse.env" -}}
- { name: SYNAPSE_SERVER_NAME, value: {{ required "serverName (the domain in user IDs)" .Values.serverName | quote }} }
{{- with .Values.publicBaseurl }}
- { name: SYNAPSE_PUBLIC_BASEURL, value: {{ . | quote }} }
{{- end }}
- { name: SYNAPSE_ENABLE_REGISTRATION, value: {{ .Values.enableRegistration | quote }} }
- { name: SYNAPSE_METRICS, value: {{ .Values.metrics.enabled | quote }} }
- { name: SYNAPSE_METRICS_PORT, value: {{ .Values.metrics.port | quote }} }
{{- if .Values.ingress.enabled }}
- { name: SYNAPSE_X_FORWARDED, value: "true" }
{{- end }}
{{- range $env, $key := dict "SYNAPSE_REGISTRATION_SHARED_SECRET" "registration-shared-secret" "SYNAPSE_MACAROON_SECRET_KEY" "macaroon-secret-key" "SYNAPSE_FORM_SECRET" "form-secret" }}
- name: {{ $env }}
  valueFrom:
    secretKeyRef: { name: {{ include "synapse.secretName" $ }}, key: {{ $key }} }
{{- end }}
{{- if .Values.postgresql.enabled }}
- { name: SYNAPSE_DB_HOST, value: {{ printf "%s-postgresql" .Release.Name | quote }} }
- { name: SYNAPSE_DB_USER, value: {{ .Values.postgresql.auth.username | quote }} }
- { name: SYNAPSE_DB_NAME, value: {{ .Values.postgresql.auth.database | quote }} }
- name: SYNAPSE_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-postgresql" .Release.Name }}, key: postgres-password }
{{- else }}
- { name: SYNAPSE_DB_HOST, value: {{ required "externalDatabase.host (or postgresql.enabled)" .Values.externalDatabase.host | quote }} }
- { name: SYNAPSE_DB_PORT, value: {{ .Values.externalDatabase.port | quote }} }
- { name: SYNAPSE_DB_USER, value: {{ .Values.externalDatabase.username | quote }} }
- { name: SYNAPSE_DB_NAME, value: {{ .Values.externalDatabase.database | quote }} }
- name: SYNAPSE_DB_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ required "externalDatabase.existingSecret" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} }
{{- end }}
{{- end -}}
