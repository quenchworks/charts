{{- define "fleetbase.name" -}}{{ printf "%s-%s" (include "quench-common.fullname" .ctx) .component | trunc 63 | trimSuffix "-" }}{{- end -}}

{{- define "fleetbase.secretName" -}}{{ .Values.existingSecret | default (include "quench-common.fullname" .) }}{{- end -}}

{{- define "fleetbase.pvcName" -}}{{ .Values.persistence.existingClaim | default (include "quench-common.fullname" .) }}{{- end -}}

{{- define "fleetbase.labels" -}}
{{ include "quench-common.labels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "fleetbase.selector" -}}
{{ include "quench-common.selectorLabels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "fleetbase.consoleImage" -}}{{ .Values.console.image.repository }}@{{ .Values.console.image.digest }}{{- end -}}
{{- define "fleetbase.socketImage" -}}{{ .Values.socket.image.repository }}@{{ .Values.socket.image.digest }}{{- end -}}

{{/* The API's environment, shared by the web, queue, scheduler and deploy containers. Passwords
     come from the subcharts' own Secrets: a copy made here would not match on a first install. */}}
{{- define "fleetbase.apiEnv" -}}
{{- $mysql := printf "%s-mysql" .Release.Name -}}
{{- $valkey := printf "%s-valkey" .Release.Name -}}
- name: APP_KEY
  valueFrom: { secretKeyRef: { name: {{ include "fleetbase.secretName" . }}, key: app-key } }
- { name: APP_URL, value: {{ .Values.urls.api | quote }} }
- { name: CONSOLE_HOST, value: {{ .Values.urls.console | quote }} }
- { name: FRONTEND_HOSTS, value: {{ .Values.urls.console | quote }} }
{{- if .Values.mysql.enabled }}
- name: MYSQL_ROOT_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ $mysql }}, key: mysql-root-password } }
- { name: DATABASE_URL, value: "mysql://root:$(MYSQL_ROOT_PASSWORD)@{{ $mysql }}:3306/fleetbase" }
{{- else }}
- name: DATABASE_URL
  valueFrom: { secretKeyRef: { name: {{ required "externalDatabase.existingSecret is required when mysql.enabled is false" .Values.externalDatabase.existingSecret }}, key: {{ .Values.externalDatabase.existingSecretKey }} } }
{{- end }}
{{- if .Values.valkey.enabled }}
- { name: REDIS_HOST, value: {{ $valkey | quote }} }
- { name: REDIS_PORT, value: "6379" }
- name: REDIS_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ $valkey }}, key: valkey-password } }
{{- else }}
- { name: REDIS_HOST, value: {{ required "externalRedis.host is required when valkey.enabled is false" .Values.externalRedis.host | quote }} }
- { name: REDIS_PORT, value: {{ .Values.externalRedis.port | quote }} }
{{- if .Values.externalRedis.existingSecret }}
- name: REDIS_PASSWORD
  valueFrom: { secretKeyRef: { name: {{ .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} } }
{{- end }}
{{- end }}
- { name: CACHE_DRIVER, value: redis }
- { name: QUEUE_CONNECTION, value: redis }
- { name: BROADCAST_DRIVER, value: socketcluster }
- { name: SOCKETCLUSTER_AUTH_ENABLED, value: {{ ne .Values.socket.authMode "off" | quote }} }
- name: SOCKETCLUSTER_AUTH_KEY
  valueFrom: { secretKeyRef: { name: {{ include "fleetbase.secretName" . }}, key: socket-key } }
- { name: SOCKETCLUSTER_PUBLISH_URL, value: "http://{{ include "fleetbase.name" (dict "ctx" . "component" "socket") }}:8001" }
- { name: SOCKETCLUSTER_HOST, value: {{ .Values.urls.socketHost | quote }} }
- { name: SOCKETCLUSTER_PORT, value: {{ .Values.urls.socketPort | quote }} }
- { name: SOCKETCLUSTER_SECURE, value: {{ .Values.urls.socketSecure | quote }} }
- { name: TELEMETRY_DISABLED, value: {{ .Values.telemetry.disabled | quote }} }
{{- with .Values.extraEnvVars }}
{{ toYaml . }}
{{- end }}
{{- end -}}
