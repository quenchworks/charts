{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "tubearchivist.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "tubearchivist.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* TubeArchivist settings. REDIS_CON splices the bundled valkey's password in by Kubernetes $(VAR) expansion
     (generated passwords are alphanumeric, URL-safe). The bundled Elasticsearch runs without security, so
     ELASTIC_PASSWORD only has to be set. */}}
{{- define "tubearchivist.env" -}}
- { name: TA_HOST, value: {{ join " " .Values.hosts | quote }} }
- { name: TA_USERNAME, value: {{ .Values.admin.username | quote }} }
- name: TA_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "tubearchivist.secretName" . }}, key: password }
- { name: TZ, value: {{ .Values.timezone | quote }} }
{{- if .Values.elasticsearch.enabled }}
- { name: ES_URL, value: "http://{{ .Release.Name }}-elasticsearch:9200" }
- { name: ELASTIC_PASSWORD, value: "security-disabled" }
- { name: ES_SNAPSHOT_DIR, value: "/data/snapshot" }   # inside the subchart's path.repo
{{- else if and .Values.externalElasticsearch.url .Values.externalElasticsearch.existingSecret }}
- { name: ES_URL, value: {{ .Values.externalElasticsearch.url | quote }} }
- name: ELASTIC_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalElasticsearch.existingSecret }}, key: {{ .Values.externalElasticsearch.existingSecretKey }} }
{{- with .Values.externalElasticsearch.snapshotDir }}
- { name: ES_SNAPSHOT_DIR, value: {{ . | quote }} }
{{- end }}
{{- else }}
{{- fail "set elasticsearch.enabled, or externalElasticsearch.url and externalElasticsearch.existingSecret" }}
{{- end }}
{{- if .Values.valkey.enabled }}
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ printf "%s-valkey" .Release.Name }}, key: valkey-password }
- { name: REDIS_CON, value: "redis://:$(REDIS_PASSWORD)@{{ .Release.Name }}-valkey:6379" }
{{- else if .Values.externalRedis.existingSecret }}
- name: REDIS_CON
  valueFrom:
    secretKeyRef: { name: {{ .Values.externalRedis.existingSecret }}, key: {{ .Values.externalRedis.existingSecretKey }} }
{{- else }}
{{- fail "set valkey.enabled, or externalRedis.existingSecret with a redis:// URL" }}
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}
