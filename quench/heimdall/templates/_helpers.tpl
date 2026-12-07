{{/* Every port Heimdall listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "heimdall.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "heimdall.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "heimdall.secretName" -}}
{{- .Values.appKey.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "heimdall.env" -}}
- name: APP_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "heimdall.secretName" . }}, key: app-key }
- name: HEIMDALL_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
{{- with .Values.appURL }}
- { name: APP_URL, value: {{ . | quote }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
