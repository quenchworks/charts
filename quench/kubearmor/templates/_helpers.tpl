{{- define "kubearmor.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{/* Labels for one component; kubearmor-app is what the daemon, relay and controller select on. */}}
{{- define "kubearmor.labels" -}}
{{ include "quench-common.labels" .ctx }}
app.kubernetes.io/component: {{ .component }}
kubearmor-app: {{ .app }}
{{- end -}}
