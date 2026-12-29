{{/*
Common labels for the umbrella's own glue objects. The subcharts label their
own objects via quench-common; these helpers cover the resources this chart
templates directly (the shared-config Secret).
*/}}
{{- define "remote-desktop-stack.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: remote-desktop-stack
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end -}}
