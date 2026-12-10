{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "transmission.ports" -}}
{{- toJson (list (dict "name" "http" "port" 9091 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "transmission.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "transmission.downloadsClaim" -}}
{{- .Values.downloads.existingClaim | default (printf "%s-downloads" (include "quench-common.fullname" .)) -}}
{{- end -}}

{{- define "transmission.secretName" -}}
{{- .Values.auth.existingSecret | default (printf "%s-auth" (include "quench-common.fullname" .)) -}}
{{- end -}}

{{- define "transmission.busybox" -}}
{{- printf "%s@%s" .Values.busybox.repository .Values.busybox.digest -}}
{{- end -}}
