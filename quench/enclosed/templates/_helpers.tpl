{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "enclosed.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8787 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "enclosed.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "enclosed.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Settings (the image sets the port; notes go to /app/.data). */}}
{{- define "enclosed.env" -}}
- name: AUTHENTICATION_JWT_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "enclosed.secretName" . }}, key: jwt-secret }
{{- if or .Values.auth.users .Values.auth.existingSecret }}
- { name: PUBLIC_IS_AUTHENTICATION_REQUIRED, value: "true" }
- name: AUTHENTICATION_USERS
  valueFrom:
    secretKeyRef: { name: {{ include "enclosed.secretName" . }}, key: users }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
