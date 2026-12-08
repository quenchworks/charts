{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "lubelogger.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "lubelogger.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Settings (the image sets the port and HOME=/App/data). */}}
{{- define "lubelogger.env" -}}
{{- with .Values.externalDatabase.existingSecret }}
- name: POSTGRES_CONNECTION
  valueFrom:
    secretKeyRef: { name: {{ . }}, key: connection }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
