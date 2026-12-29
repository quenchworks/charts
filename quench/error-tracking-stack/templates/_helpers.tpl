{{/*
Common labels for the umbrella's own glue objects. The subcharts label their
own objects via quench-common; these helpers cover the resources this chart
templates directly (the shared-config Secret).
*/}}
{{- define "error-tracking-stack.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: error-tracking-stack
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end -}}

{{/* The ID of the first person in Keycloak, which GlitchTip knows people by. It is no secret, and stays the same for a release. */}}
{{- define "error-tracking-stack.first-id" -}}
{{- $h := printf "%s/%s/error-tracking-stack" .Release.Namespace .Release.Name | sha256sum -}}
{{- printf "%s-%s-4%s-8%s-%s" (substr 0 8 $h) (substr 8 12 $h) (substr 12 15 $h) (substr 15 18 $h) (substr 18 30 $h) -}}
{{- end -}}
