{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "athens.ports" -}}
{{- toJson (list (dict "name" "http" "port" 3000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* Athens settings as ATHENS_* env (it runs on defaults plus env, with no config file). */}}
{{- define "athens.env" -}}
- { name: ATHENS_STORAGE_TYPE, value: disk }
- { name: ATHENS_DISK_STORAGE_ROOT, value: /var/lib/athens/storage }
- { name: ATHENS_LOG_LEVEL, value: {{ .Values.logLevel | quote }} }
- { name: ATHENS_DOWNLOAD_MODE, value: {{ .Values.downloadMode | quote }} }
- { name: ATHENS_GO_BINARY_ENV_VARS, value: {{ join "; " .Values.goEnv | quote }} }
{{- end -}}
