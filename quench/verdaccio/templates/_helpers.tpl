{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "verdaccio.ports" -}}
{{- toJson (list (dict "name" "http" "port" 4873 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The Secret holding the htpasswd file. */}}
{{- define "verdaccio.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* config.yaml: .Values.config, with storage and the htpasswd file pinned to the chart's mounts. */}}
{{- define "verdaccio.config" -}}
{{- $cfg := deepCopy .Values.config -}}
{{- $_ := set $cfg "storage" "/verdaccio/storage/data" -}}
{{- $_ := set $cfg "plugins" "/verdaccio/plugins" -}}
{{- $_ := set $cfg "auth" (dict "htpasswd" (dict "file" "/verdaccio/auth/htpasswd" "max_users" (int .Values.auth.maxUsers))) -}}
{{- toYaml $cfg -}}
{{- end -}}
