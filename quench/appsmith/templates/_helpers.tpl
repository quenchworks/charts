{{- define "appsmith.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "appsmith.secretName" -}}
{{- .Values.encryption.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
