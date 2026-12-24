{{/* Every port Jellyfin listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "jellyfin.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8096 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "jellyfin.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "jellyfin.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
