{{/*
Kubeflow looks these objects up by fixed names (kfp-launcher, pipeline-runner, ml-pipeline...), so there is one
install per namespace, as upstream has it.
*/}}
{{- define "kfp.labels" -}}
{{ include "quench-common.labels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "kfp.selectorLabels" -}}
{{ include "quench-common.selectorLabels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* repo@digest of one entry under .Values.images */}}
{{- define "kfp.image" -}}
{{- $i := index .ctx.Values.images .image -}}
{{- include "quench-common.image" (dict "Values" (dict "image" $i)) -}}
{{- end -}}

{{/* The MySQL in use: the bundled one or externalDatabase. */}}
{{- define "kfp.db" -}}
{{- if .Values.mysql.enabled -}}
{{- dict "host" (printf "%s-mysql" .Release.Name) "port" 3306 "user" "root" "secret" (.Values.mysql.auth.existingSecret | default (printf "%s-mysql" .Release.Name)) "key" (ternary .Values.mysql.auth.existingSecretRootPasswordKey "mysql-root-password" (ne (.Values.mysql.auth.existingSecret | default "") "")) | toJson -}}
{{- else -}}
{{- $e := .Values.externalDatabase -}}
{{- dict "host" (required "externalDatabase.host is required when mysql.enabled=false" $e.host) "port" $e.port "user" $e.user "secret" (required "externalDatabase.existingSecret is required when mysql.enabled=false" $e.existingSecret) "key" $e.existingSecretKey | toJson -}}
{{- end -}}
{{- end -}}

{{/* The S3 store in use: the bundled SeaweedFS or externalObjectStore. Both read their keys from objectStoreSecret. */}}
{{- define "kfp.store" -}}
{{- if .Values.seaweedfs.enabled -}}
{{- dict "host" (printf "%s-seaweedfs.%s.svc" .Release.Name .Release.Namespace) "port" 8333 "secure" false "region" "us-east-1" | toJson -}}
{{- else -}}
{{- $e := .Values.externalObjectStore -}}
{{- dict "host" (required "externalObjectStore.host is required when seaweedfs.enabled=false" $e.host) "port" $e.port "secure" $e.secure "region" $e.region | toJson -}}
{{- end -}}
{{- end -}}

{{- define "kfp.endpoint" -}}
{{- $s := include "kfp.store" . | fromJson -}}
{{- printf "%s:%v" $s.host $s.port -}}
{{- end -}}

{{/* Everything of a pod template above its containers. */}}
{{- define "kfp.podHead" -}}
metadata:
  {{- if .config }}
  annotations:
    checksum/config: {{ .config | sha256sum }}
    {{- with .ctx.Values.podAnnotations }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  {{- else }}
  {{- include "quench-common.podAnnotations" .ctx | nindent 2 }}
  {{- end }}
  labels:
    {{- include "kfp.selectorLabels" . | nindent 4 }}
    {{- include "quench-common.podLabels" .ctx | nindent 4 }}
spec:
  serviceAccountName: {{ .serviceAccount | default "default" }}
  automountServiceAccountToken: {{ ne (.serviceAccount | default "") "" }}
  enableServiceLinks: false
  securityContext:
    {{- include "quench-common.podSecurityContext" .ctx | nindent 4 }}
  {{- include "quench-common.podSpecFields" .ctx | nindent 2 }}
  {{- with .waitFor }}
  initContainers:
    {{- range . }}
    - name: wait-for-{{ .name }}
      image: {{ include "kfp.image" (dict "ctx" $.ctx "image" "busybox") }}
      imagePullPolicy: {{ $.ctx.Values.images.busybox.pullPolicy }}
      command: ["sh", "-c", "until nc -z -w 3 \"$0\" \"$1\"; do echo waiting for \"$0\"; sleep 3; done", {{ .host | quote }}, {{ .port | quote }}]
      securityContext:
        {{- include "quench-common.containerSecurityContext" $.ctx | nindent 8 }}
      resources:
        requests: { cpu: 5m, memory: 8Mi }
        limits: { cpu: 100m, memory: 32Mi }
    {{- end }}
  {{- end }}
{{- end -}}

{{/* The keys a container starts with. */}}
{{- define "kfp.container" -}}
image: {{ include "kfp.image" . }}
imagePullPolicy: {{ (index .ctx.Values.images .image).pullPolicy }}
securityContext:
  {{- include "quench-common.containerSecurityContext" .ctx | nindent 2 }}
{{- end -}}
