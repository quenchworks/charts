{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "kellnr.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The Secret holding the admin password and token. */}}
{{- define "kellnr.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Kellnr settings as KELLNR_* variables (section__key), from .Values.origin and .Values.settings. */}}
{{- define "kellnr.env" -}}
{{- $o := .Values.origin -}}
{{- $host := $o.hostname | default (printf "%s.%s.svc" (include "quench-common.fullname" .) .Release.Namespace) -}}
{{- $port := $o.port | default .Values.service.port -}}
{{- $e := dict "KELLNR_ORIGIN__HOSTNAME" $host "KELLNR_ORIGIN__PORT" (toString $port) "KELLNR_ORIGIN__PROTOCOL" $o.protocol -}}
{{- range $k, $v := .Values.settings }}{{ $_ := set $e (printf "KELLNR_%s" (upper $k)) (toString $v) }}{{ end -}}
{{- toJson $e -}}
{{- end -}}
