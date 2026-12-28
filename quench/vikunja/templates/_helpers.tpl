{{- define "vikunja.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* Headless service that governs the StatefulSet (stable pod DNS) */}}
{{- define "vikunja.headlessName" -}}
{{- printf "%s-headless" (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* "true" when this chart makes the secret that signs the sessions: not when somebody brings it, in extraEnvVars or in a Secret or
ConfigMap that this chart cannot read. */}}
{{- define "vikunja.createsSecret" -}}
{{- $own := or .Values.extraEnvVarsSecret .Values.extraEnvVarsCM -}}
{{- range .Values.extraEnvVars }}{{- if has .name (list "VIKUNJA_SERVICE_SECRET" "VIKUNJA_SERVICE_JWTSECRET" "VIKUNJA_SERVICE_SECRET_FILE" "VIKUNJA_SERVICE_JWTSECRET_FILE") }}{{- $own = true }}{{- end }}{{- end -}}
{{- if not $own }}true{{- end -}}
{{- end -}}
