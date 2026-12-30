{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "opencloud.ports" -}}
{{- toJson (list (dict "name" "http" "port" 9200 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The proxy's own scheme: HTTPS with a self-signed certificate unless proxyTls is off (TLS ends at an ingress). */}}
{{- define "opencloud.scheme" -}}
{{- if .Values.proxyTls }}https{{ else }}http{{ end -}}
{{- end -}}

{{/*
OpenCloud settings. OC_URL is the address users reach; the built-in identity provider refuses one that is not
https. The server also uploads to itself through <url>/data, so GATEWAY_FRONTEND_PUBLIC_URL points that
at the pod's own port instead of out through the ingress.
*/}}
{{- define "opencloud.env" -}}
{{- $url := .Values.publicUrl | default "https://localhost:9200" | trimSuffix "/" }}
{{- if not (hasPrefix "https://" $url) }}{{ fail "publicUrl must start with https:// (the built-in identity provider refuses http)" }}{{ end }}
- { name: OC_URL, value: {{ $url | quote }} }
- { name: GATEWAY_FRONTEND_PUBLIC_URL, value: {{ printf "%s://localhost:9200" (include "opencloud.scheme" .) | quote }} }
- { name: PROXY_TLS, value: {{ .Values.proxyTls | quote }} }
# opencloud init runs on the first start only; without a value its --insecure flag would prompt
- { name: OC_INSECURE, value: {{ .Values.insecure | quote }} }
- { name: PROXY_ENABLE_BASIC_AUTH, value: {{ .Values.enableBasicAuth | quote }} }
- name: ADMIN_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ .Values.admin.existingSecret | default (include "quench-common.fullname" .) }}, key: {{ .Values.admin.existingSecretKey }} } }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
