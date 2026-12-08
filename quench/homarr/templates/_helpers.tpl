{{/* Every port Homarr listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "homarr.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 7575 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "homarr.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "homarr.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "homarr.env" -}}
- name: AUTH_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "homarr.secretName" . }}, key: auth-secret }
- name: SECRET_ENCRYPTION_KEY
  valueFrom:
    secretKeyRef: { name: {{ include "homarr.secretName" . }}, key: secret-encryption-key }
{{- with .Values.trustedProxies }}
- { name: HOMARR_TRUSTED_PROXIES, value: {{ join "," . | quote }} }
{{- end }}
{{- if .Values.externalRedis.host }}
- { name: REDIS_IS_EXTERNAL, value: "true" }
- { name: REDIS_HOST, value: {{ .Values.externalRedis.host | quote }} }
- { name: REDIS_PORT, value: {{ .Values.externalRedis.port | quote }} }
{{- end }}
{{- if include "quench-common.tls.enabled" . }}
- { name: HOMARR_TLS_CERT, value: /tls/tls.crt }
- { name: HOMARR_TLS_KEY, value: /tls/tls.key }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
