{{/*
Common labels for the umbrella's own glue objects. The subcharts label their own
objects via quench-common; these helpers cover the resources this chart templates
directly (Vector, kube-state-metrics, node-exporter, VM RBAC/scrape,
the datasource/dashboard ConfigMaps).
*/}}
{{- define "victoria-stack.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: victoria-stack
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end -}}

{{/* Fully-qualified names of the subchart Services (quench-common fullname ==
     <release>-<chart>, no fullnameOverride). */}}
{{- define "victoria-stack.victoriametricsName" -}}
{{- printf "%s-victoriametrics" .Release.Name -}}
{{- end -}}

{{- define "victoria-stack.victorialogsName" -}}
{{- printf "%s-victorialogs" .Release.Name -}}
{{- end -}}

{{/* Vector DaemonSet object name. */}}
{{- define "victoria-stack.vectorName" -}}
{{- printf "%s-vector" .Release.Name -}}
{{- end -}}

{{- define "victoria-stack.vectorLabels" -}}
{{ include "victoria-stack.labels" . }}
app.kubernetes.io/name: vector
app.kubernetes.io/component: log-shipper
{{- end -}}

{{- define "victoria-stack.vectorSelectorLabels" -}}
app.kubernetes.io/name: vector
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: log-shipper
{{- end -}}

{{/* kube-state-metrics object name. */}}
{{- define "victoria-stack.ksmName" -}}
{{- printf "%s-kube-state-metrics" .Release.Name -}}
{{- end -}}

{{- define "victoria-stack.ksmLabels" -}}
{{ include "victoria-stack.labels" . }}
app.kubernetes.io/name: kube-state-metrics
app.kubernetes.io/component: exporter
{{- end -}}

{{- define "victoria-stack.ksmSelectorLabels" -}}
app.kubernetes.io/name: kube-state-metrics
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: exporter
{{- end -}}

{{/* node-exporter object name. */}}
{{- define "victoria-stack.nodeExporterName" -}}
{{- printf "%s-node-exporter" .Release.Name -}}
{{- end -}}
