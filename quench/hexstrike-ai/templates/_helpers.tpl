{{/* Every port HexStrike listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "hexstrike-ai.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8888 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "hexstrike-ai.secretName" -}}
{{- .Values.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
