{{/* The metrics port, when they are on: container, Service and NetworkPolicy. */}}
{{- define "diun.ports" -}}
{{- $p := list -}}
{{- if .Values.metrics.enabled -}}
{{- $p = append $p (dict "name" "metrics" "port" 9090 "servicePort" (int .Values.service.port) "protocol" "TCP") -}}
{{- end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "diun.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "diun.secretName" -}}
{{- .Values.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* diun.yml: the user's, with the metrics switch of this chart. */}}
{{- define "diun.config" -}}
{{- $c := deepCopy .Values.config -}}
{{- if .Values.metrics.enabled -}}
{{- $_ := set $c "metrics" (mergeOverwrite (dict "enabled" true "addr" ":9090") (get $c "metrics" | default dict)) -}}
{{- end -}}
{{- toYaml $c -}}
{{- end -}}

{{/* Namespaces to read Pods in. Empty: the whole cluster, also when namespaces are only excluded with "!". */}}
{{- define "diun.namespaces" -}}
{{- $out := list -}}
{{- $k := (.Values.config.providers | default dict).kubernetes -}}
{{- if kindIs "map" $k -}}
{{- range $k.namespaces }}{{ if not (hasPrefix "!" .) }}{{ $out = append $out . }}{{ end }}{{ end -}}
{{- end -}}
{{- toJson $out -}}
{{- end -}}
