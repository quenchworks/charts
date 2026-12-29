{{/* Every port Dagu listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "dagu.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "dagu.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "dagu.env" -}}
- { name: DAGU_AUTH_BUILTIN_INITIAL_ADMIN_USERNAME, value: {{ .Values.admin.username | quote }} }
- { name: DAGU_AUTH_BUILTIN_INITIAL_ADMIN_PASSWORD_FILE, value: /run/dagu/admin-password }
- { name: DAGU_TZ, value: {{ .Values.timezone | quote }} }
{{- with .Values.publicURL }}
- { name: DAGU_PUBLIC_URL, value: {{ . | quote }} }
{{- end }}
{{- with .Values.drainSeconds }}
- { name: DAGU_SIGNAL_DRAIN_TIMEOUT, value: "{{ . }}s" }
{{- end }}
{{- if include "quench-common.tls.enabled" . }}
- { name: DAGU_CERT_FILE, value: /tls/tls.crt }
- { name: DAGU_KEY_FILE, value: /tls/tls.key }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
