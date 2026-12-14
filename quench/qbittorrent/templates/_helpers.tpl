{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "qbittorrent.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "qbittorrent.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}


{{- define "qbittorrent.downloadsClaim" -}}
{{- .Values.downloads.existingClaim | default (printf "%s-downloads" (include "quench-common.fullname" .)) -}}
{{- end -}}
