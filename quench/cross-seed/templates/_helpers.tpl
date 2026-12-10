{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "cross-seed.ports" -}}
{{- toJson (list (dict "name" "http" "port" 2468 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "cross-seed.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "cross-seed.secretName" -}}
{{- .Values.auth.existingSecret | default (printf "%s-auth" (include "quench-common.fullname" .)) -}}
{{- end -}}
