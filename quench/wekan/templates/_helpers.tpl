{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "wekan.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* Wekan settings. Attachments and avatars live on the data volume (WRITABLE_PATH=/data in the image). */}}
{{- define "wekan.env" -}}
{{- $mongo := printf "%s-mongodb" .Release.Name }}
{{- if .Values.mongodb.enabled }}
{{- /* read from the MongoDB chart's own Secret: a copy made here would not match on a first install */}}
- name: MONGODB_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ .Values.mongodb.auth.existingSecret | default $mongo }}, key: {{ .Values.mongodb.auth.existingSecretPasswordKey }} } }
- { name: MONGO_URL, value: "mongodb://{{ .Values.mongodb.auth.rootUsername }}:$(MONGODB_PASSWORD)@{{ $mongo }}:27017/wekan?authSource=admin" }
{{- else }}
- name: MONGO_URL
  valueFrom: { secretKeyRef: { name: {{ required "externalMongodb.existingSecret is required when mongodb.enabled is false" .Values.externalMongodb.existingSecret }}, key: {{ .Values.externalMongodb.existingSecretKey }} } }
{{- end }}
- { name: ROOT_URL, value: {{ .Values.rootUrl | default (printf "http://%s.%s:%v" (include "quench-common.fullname" .) .Release.Namespace .Values.service.port) | trimSuffix "/" | quote }} }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
