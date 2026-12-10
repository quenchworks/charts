{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "prowlarr.ports" -}}
{{- toJson (list (dict "name" "http" "port" 9696 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "prowlarr.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "prowlarr.secretName" -}}
{{- .Values.auth.existingSecret | default (printf "%s-auth" (include "quench-common.fullname" .)) -}}
{{- end -}}
