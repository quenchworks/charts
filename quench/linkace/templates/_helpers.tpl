{{/* Every port LinkAce listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "linkace.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "linkace.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "linkace.secretName" -}}
{{- .Values.appKey.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "linkace.url" -}}
{{- .Values.appURL | default (printf "%s://localhost:8080" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true"))) -}}
{{- end -}}

{{- define "linkace.env" -}}
- name: APP_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "linkace.secretName" . }}, key: app-key }
- { name: APP_URL, value: {{ include "linkace.url" . | quote }} }
- { name: ADMIN_NAME, value: {{ .Values.admin.name | quote }} }
- { name: ADMIN_EMAIL, value: {{ .Values.admin.email | quote }} }
- name: ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
{{- /* LinkAce gives a person who signs in through a provider the account with the same address: only when the provider checked it */}}
{{- $defaults := dict "SSO_REQUIRE_VERIFIED_EMAIL" "true" "SESSION_SECURE_COOKIE" (toString (hasPrefix "https://" (include "linkace.url" .))) }}
{{- range $k, $v := merge (deepCopy .Values.settings) $defaults }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
