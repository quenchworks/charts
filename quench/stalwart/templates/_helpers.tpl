{{/* Every listener Stalwart creates on first start, as {name, port}: container, Service and NetworkPolicy. */}}
{{- define "stalwart.ports" -}}
{{- $ports := list -}}
{{- range $name, $port := .Values.service.ports }}{{ $ports = append $ports (dict "name" $name "port" (int $port)) }}{{ end -}}
{{- toJson $ports -}}
{{- end -}}

{{- define "stalwart.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "stalwart.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
