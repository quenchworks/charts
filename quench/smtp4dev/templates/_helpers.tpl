{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "smtp4dev.ports" -}}
{{- $p := .Values.service.ports -}}
{{- toJson (list
  (dict "name" "http" "port" 8080 "servicePort" (int $p.http) "protocol" "TCP")
  (dict "name" "smtp" "port" 2525 "servicePort" (int $p.smtp) "protocol" "TCP")
  (dict "name" "imap" "port" 1143 "servicePort" (int $p.imap) "protocol" "TCP")
  (dict "name" "pop3" "port" 1110 "servicePort" (int $p.pop3) "protocol" "TCP")) -}}
{{- end -}}

{{- define "smtp4dev.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Settings (the image sets the ports and the data dir /smtp4dev). */}}
{{- define "smtp4dev.env" -}}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
