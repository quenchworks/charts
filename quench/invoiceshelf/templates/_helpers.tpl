{{/* Every port InvoiceShelf listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "invoiceshelf.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "invoiceshelf.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "invoiceshelf.secretName" -}}
{{- .Values.appKey.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "invoiceshelf.url" -}}
{{- .Values.appURL | default (printf "%s://localhost:8080" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true"))) -}}
{{- end -}}

{{- define "invoiceshelf.env" -}}
- name: APP_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "invoiceshelf.secretName" . }}, key: app-key }
- { name: APP_URL, value: {{ include "invoiceshelf.url" . | quote }} }
- { name: ADMIN_NAME, value: {{ .Values.admin.name | quote }} }
- { name: ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- { name: COMPANY_NAME, value: {{ .Values.company.name | quote }} }
- { name: COMPANY_COUNTRY, value: {{ .Values.company.country | quote }} }
- { name: COMPANY_CURRENCY, value: {{ .Values.company.currency | quote }} }
- { name: COMPANY_TIMEZONE, value: {{ .Values.company.timezone | quote }} }
- name: ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
{{- $defaults := dict "SESSION_SECURE_COOKIE" (toString (hasPrefix "https://" (include "invoiceshelf.url" .))) }}
{{- range $k, $v := merge (deepCopy .Values.settings) $defaults }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
