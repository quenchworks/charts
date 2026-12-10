{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "recyclarr.ports" -}}
{{- toJson (list (dict "name" "http" "port" 7982 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "recyclarr.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "recyclarr.secretName" -}}
{{- .Values.auth.existingSecret | default (printf "%s-auth" (include "quench-common.fullname" .)) -}}
{{- end -}}
