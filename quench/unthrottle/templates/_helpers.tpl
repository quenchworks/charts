{{/* Labels, names, image and security contexts come from quench-common. */}}
{{- define "unthrottle.env" -}}
- name: LOG_LEVEL
  value: {{ .Values.logLevel | quote }}
{{- with .Values.otlpEndpoint }}
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ tpl . $ | quote }}
{{- end }}
{{- end }}

{{/* Pod annotations for one component: prometheus.io scrape hints plus the component's podAnnotations.
     Call with (dict "ctx" $ "port" <port> "extra" <map>). */}}
{{- define "unthrottle.podAnnotations" -}}
{{- $a := dict -}}
{{- if .ctx.Values.scrapeAnnotations -}}
{{- $_ := set $a "prometheus.io/scrape" "true" -}}
{{- $_ := set $a "prometheus.io/port" (toString .port) -}}
{{- $_ := set $a "prometheus.io/path" "/metrics" -}}
{{- end -}}
{{- $a = merge (deepCopy (.extra | default dict)) $a -}}
{{- with $a }}
annotations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
