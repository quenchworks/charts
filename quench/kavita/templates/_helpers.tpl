{{/* Every port Kavita listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "kavita.ports" -}}
{{- toJson (list (dict "name" "http" "port" 5000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "kavita.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "kavita.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
