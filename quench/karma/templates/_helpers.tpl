{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "karma.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* karma.yaml: .Values.config, plus the bundled Alertmanager as a server when it is enabled. */}}
{{- define "karma.config" -}}
{{- $cfg := deepCopy .Values.config -}}
{{- $am := get $cfg "alertmanager" | default dict -}}
{{- $servers := get $am "servers" | default list -}}
{{- if .Values.alertmanager.enabled }}
{{- $servers = append $servers (dict "name" "default" "uri" (printf "http://%s-alertmanager:9093" .Release.Name) "proxy" true) -}}
{{- end }}
{{- if not $servers }}{{ fail "karma needs an Alertmanager: list one under config.alertmanager.servers or set alertmanager.enabled" }}{{ end }}
{{- $_ := set $am "servers" $servers -}}
{{- $_ := set $cfg "alertmanager" $am -}}
{{- toYaml $cfg -}}
{{- end -}}
