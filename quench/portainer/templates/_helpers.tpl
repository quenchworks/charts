{{/* Every port the pod listens on, as {name, port, protocol}: container and NetworkPolicy.
     http only without httpDisabled, edge only with edge.enabled. */}}
{{- define "portainer.ports" -}}
{{- $p := list (dict "name" "https" "port" 9443 "protocol" "TCP") -}}
{{- if not .Values.httpDisabled }}{{ $p = prepend $p (dict "name" "http" "port" 9000 "protocol" "TCP") }}{{ end -}}
{{- if .Values.edge.enabled }}{{ $p = append $p (dict "name" "edge" "port" 8000 "protocol" "TCP") }}{{ end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "portainer.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "portainer.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
