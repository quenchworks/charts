{{/* Every port the web server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "karakeep.ports" -}}
{{- toJson (list (dict "name" "http" "port" 3000 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "karakeep.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "karakeep.secretName" -}}
{{- .Values.auth.existingSecret | default (printf "%s-auth" (include "quench-common.fullname" .)) -}}
{{- end -}}

{{/* The environment the migrations, the web server and the workers share. NEXTAUTH_SECRET signs sessions;
     NEXTAUTH_URL is the address users open (better-auth checks request origins against it). */}}
{{- define "karakeep.env" -}}
- { name: DATA_DIR, value: /data }
- { name: NEXTAUTH_URL, value: {{ tpl .Values.url . | quote }} }
- name: NEXTAUTH_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "karakeep.secretName" . }}, key: {{ ternary .Values.auth.existingSecretKey "nextauth-secret" (ne .Values.auth.existingSecret "") }} }
{{- if .Values.meilisearch.enabled }}
- { name: MEILI_ADDR, value: {{ printf "http://%s-meilisearch:%v" .Release.Name .Values.meilisearch.service.port | quote }} }
- name: MEILI_MASTER_KEY
  valueFrom:
    secretKeyRef: { name: {{ .Values.meilisearch.auth.existingSecret | default (printf "%s-meilisearch-masterkey" .Release.Name) }}, key: {{ .Values.meilisearch.auth.existingSecretKey }} }
{{- else if .Values.externalMeilisearch.url }}
- { name: MEILI_ADDR, value: {{ .Values.externalMeilisearch.url | quote }} }
- name: MEILI_MASTER_KEY
  valueFrom:
    secretKeyRef: { name: {{ required "externalMeilisearch.existingSecret" .Values.externalMeilisearch.existingSecret }}, key: {{ .Values.externalMeilisearch.existingSecretKey }} }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ tpl (toString $v) $ | quote }} }
{{- end }}
{{ include "quench-common.extraEnvVars" . }}
{{- end -}}
