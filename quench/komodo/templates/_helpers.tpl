{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "komodo.ports" -}}
{{- toJson (list (dict "name" "http" "port" 9120 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "komodo.secretName" -}}
{{- .Values.secret.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Core settings. Key, syncs and repo cache live on the data volume's root (fsGroup-writable, no subdirectory to
     create first: the image has no shell). */}}
{{- define "komodo.env" -}}
{{- $s := include "komodo.secretName" . }}
{{- $mongo := printf "%s-mongodb" .Release.Name }}
{{- if .Values.mongodb.enabled }}
{{- /* read from the MongoDB chart's own Secret: a copy made here would not match on a first install */}}
- name: MONGODB_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ .Values.mongodb.auth.existingSecret | default $mongo }}, key: {{ .Values.mongodb.auth.existingSecretPasswordKey }} } }
- { name: KOMODO_DATABASE_URI, value: "mongodb://{{ .Values.mongodb.auth.rootUsername }}:$(MONGODB_PASSWORD)@{{ $mongo }}:27017/?authSource=admin" }
{{- else }}
- name: KOMODO_DATABASE_URI
  valueFrom: { secretKeyRef: { name: {{ required "externalMongodb.existingSecret is required when mongodb.enabled is false" .Values.externalMongodb.existingSecret }}, key: {{ .Values.externalMongodb.existingSecretKey }} } }
{{- end }}
- { name: KOMODO_HOST, value: {{ .Values.host | default (printf "http://%s.%s:%v" (include "quench-common.fullname" .) .Release.Namespace .Values.service.port) | trimSuffix "/" | quote }} }
- { name: KOMODO_LOCAL_AUTH, value: "true" }
- { name: KOMODO_INIT_ADMIN_USERNAME, value: {{ .Values.admin.username | quote }} }
- name: KOMODO_INIT_ADMIN_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ $s }}, key: admin-password } }
- name: KOMODO_JWT_SECRET
  valueFrom: { secretKeyRef: { name: {{ $s }}, key: jwt-secret } }
- name: KOMODO_WEBHOOK_SECRET
  valueFrom: { secretKeyRef: { name: {{ $s }}, key: webhook-secret } }
- { name: KOMODO_PRIVATE_KEY, value: "file:/data/core.key" }
{{- if not (hasKey .Values.settings "KOMODO_ENCRYPTION_KEY") }}
- { name: KOMODO_ENCRYPTION_KEY, value: "file:/data/encryption.key" }
{{- end }}
- { name: KOMODO_SYNC_DIRECTORY, value: /data/syncs }
- { name: KOMODO_REPO_DIRECTORY, value: /data/repo-cache }
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
