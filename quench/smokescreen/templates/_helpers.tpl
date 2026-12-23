{{/* Every port Smokescreen listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "smokescreen.ports" -}}
{{- $p := list (dict "name" "proxy" "port" (int .Values.port) "servicePort" (int .Values.port) "protocol" "TCP") -}}
{{- if .Values.metrics.enabled }}{{ $p = append $p (dict "name" "metrics" "port" 9810 "servicePort" 9810 "protocol" "TCP") }}{{ end -}}
{{- toJson $p -}}
{{- end -}}

{{/* The egress ACL: egressAcl as it is, or one rule for everyone from allowedDomains. */}}
{{- define "smokescreen.acl" -}}
{{- if and .Values.allowedDomains .Values.egressAcl }}{{ fail "set allowedDomains or egressAcl, not both: put the domains in egressAcl.default.allowed_domains" }}{{ end -}}
{{- if .Values.allowedDomains -}}
{{- toYaml (dict "version" "v1" "services" list "default" (dict "name" "default" "project" "default" "action" "enforce" "allowed_domains" .Values.allowedDomains)) -}}
{{- else if .Values.egressAcl -}}
{{- toYaml .Values.egressAcl -}}
{{- end -}}
{{- end -}}

{{/* Smokescreen reads a client's role from its TLS certificate and refuses clients without one. Unless the proxy is set
     up for certificates, they get the ACL's default rule instead. */}}
{{- define "smokescreen.anonymous" -}}
{{- $args := join " " .Values.extraArgs -}}
{{- if and (include "smokescreen.acl" .) (not (contains "--tls-" $args)) (not (contains "--config-file" $args)) }}true{{ end -}}
{{- end -}}
