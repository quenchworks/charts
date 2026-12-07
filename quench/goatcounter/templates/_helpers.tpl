{{/* Every port GoatCounter listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "goatcounter.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "goatcounter.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "goatcounter.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* GC_DB: the -db value for the server and the init container. */}}
{{- define "goatcounter.dbEnv" -}}
{{- if .Values.database.existingSecret }}
- name: GC_DB
  valueFrom:
    secretKeyRef: { name: {{ .Values.database.existingSecret }}, key: {{ .Values.database.key }} }
{{- else }}
- { name: GC_DB, value: "sqlite+/home/goatcounter/goatcounter-data/db.sqlite3" }
{{- end }}
{{- end -}}
