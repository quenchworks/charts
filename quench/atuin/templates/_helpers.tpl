{{/* Every port atuin-server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "atuin.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8888 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "atuin.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}
