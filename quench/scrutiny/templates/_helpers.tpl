{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "scrutiny.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "scrutiny.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Scrutiny's InfluxDB settings: the bundled InfluxDB 2 (its generated admin token, org and bucket) or an external
     one, then the settings map. Scrutiny makes its weekly, monthly and yearly buckets itself, so the token needs
     bucket-create rights (the bundled admin token has them). */}}
{{- define "scrutiny.env" -}}
{{- if .Values.influxdb.enabled }}
- { name: SCRUTINY_WEB_INFLUXDB_HOST, value: {{ printf "%s-influxdb" .Release.Name | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_PORT, value: "8086" }
- { name: SCRUTINY_WEB_INFLUXDB_ORG, value: {{ .Values.influxdb.auth.org | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_BUCKET, value: {{ .Values.influxdb.auth.bucket | quote }} }
- name: SCRUTINY_WEB_INFLUXDB_TOKEN
  valueFrom:
    secretKeyRef: { name: {{ .Values.influxdb.auth.existingSecret | default (printf "%s-influxdb" .Release.Name) }}, key: {{ ternary .Values.influxdb.auth.existingSecretTokenKey "admin-token" (ne .Values.influxdb.auth.existingSecret "") }} }
{{- else if .Values.externalInfluxdb.host }}
- { name: SCRUTINY_WEB_INFLUXDB_SCHEME, value: {{ .Values.externalInfluxdb.scheme | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_HOST, value: {{ .Values.externalInfluxdb.host | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_PORT, value: {{ .Values.externalInfluxdb.port | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_ORG, value: {{ .Values.externalInfluxdb.org | quote }} }
- { name: SCRUTINY_WEB_INFLUXDB_BUCKET, value: {{ .Values.externalInfluxdb.bucket | quote }} }
- name: SCRUTINY_WEB_INFLUXDB_TOKEN
  valueFrom:
    secretKeyRef: { name: {{ required "externalInfluxdb.existingSecret" .Values.externalInfluxdb.existingSecret }}, key: {{ .Values.externalInfluxdb.existingSecretKey }} }
{{- else }}
{{- fail "scrutiny needs InfluxDB 2: set influxdb.enabled, or externalInfluxdb.host" }}
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
