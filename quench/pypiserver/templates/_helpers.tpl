{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "pypiserver.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The Secret holding the htpasswd file. */}}
{{- define "pypiserver.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* pypi-server run arguments. */}}
{{- define "pypiserver.args" -}}
{{- $a := list "run" "-p" "8080" "-P" "/etc/pypiserver/htpasswd" "-a" (join "," .Values.auth.actions) -}}
{{- if .Values.overwrite }}{{ $a = append $a "--overwrite" }}{{ end -}}
{{- if .Values.fallbackUrl }}{{ $a = concat $a (list "--fallback-url" .Values.fallbackUrl) }}{{ else }}{{ $a = append $a "--disable-fallback" }}{{ end -}}
{{- $a = concat $a .Values.extraArgs (list "/data/packages") -}}
{{- toJson $a -}}
{{- end -}}
