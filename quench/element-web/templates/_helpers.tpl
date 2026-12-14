{{- define "element-web.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* The ConfigMap holding config.json, or empty when the image's sample config is served. */}}
{{- define "element-web.configMapName" -}}
{{- if .Values.existingConfigMap -}}{{ .Values.existingConfigMap }}{{- else if .Values.config -}}{{ include "quench-common.fullname" . }}-config{{- end -}}
{{- end -}}
