{{/* Every port OliveTin listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "olivetin.ports" -}}
{{- toJson (list (dict "name" "http" "port" 1337 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "olivetin.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "olivetin.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* config.yaml: the user's, with the address and the folders that this chart and the image fix. */}}
{{- define "olivetin.config" -}}
{{- $c := deepCopy .Values.config -}}
{{- $_ := set $c "listenAddressSingleHTTPFrontend" "0.0.0.0:1337" -}}
{{- $_ := set $c "webUIDir" "/usr/share/OliveTin/webui" -}}
{{- if not (hasKey $c "saveLogs") -}}
{{- $_ := set $c "saveLogs" (dict "resultsDirectory" "/var/log/olivetin") -}}
{{- end -}}
{{- toYaml $c -}}
{{- end -}}
