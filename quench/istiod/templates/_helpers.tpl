{{- define "istiod.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* "true" when istiod needs the istio-sidecar-injector ConfigMap. */}}
{{- define "istiod.injector" -}}
{{- or .Values.waypoint.enabled .Values.gateway.enabled .Values.sidecarInjection.enabled -}}
{{- end -}}
