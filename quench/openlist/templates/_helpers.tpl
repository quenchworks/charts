{{/* The port of OpenList, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "openlist.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 5244 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "openlist.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "openlist.env" -}}
- name: OPENLIST_ADMIN_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password } }
{{- with .Values.appURL }}
- { name: OPENLIST_SITE_URL, value: {{ . | quote }} }
{{- end }}
{{- with .Values.trustedProxies }}
- { name: OPENLIST_TRUSTED_PROXIES, value: {{ join "," . | quote }} }
{{- end }}
{{- /* the probes would fill the log; the filter leaves out /ping, HEAD and WebDAV folder listings */}}
- { name: OPENLIST_LOG_FILTER_ENABLE, value: "true" }
{{- if include "quench-common.tls.enabled" . }}
- { name: OPENLIST_HTTP_PORT, value: "-1" }
- { name: OPENLIST_HTTPS_PORT, value: "5244" }
- { name: OPENLIST_CERT_FILE, value: /tls/tls.crt }
- { name: OPENLIST_KEY_FILE, value: /tls/tls.key }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
