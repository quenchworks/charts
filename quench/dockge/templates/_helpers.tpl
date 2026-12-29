{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "dockge.ports" -}}
{{- toJson (list (dict "name" "http" "port" 5001 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "dockge.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* With the host socket, compose runs on the node's daemon and reads bind mounts from the node: the stacks dir
must be the same path on both sides. Without it, stacks live on the data volume. */}}
{{- define "dockge.stacksDir" -}}
{{- if .Values.docker.socket.enabled }}{{ .Values.docker.socket.stacksHostPath }}{{ else }}/app/data/stacks{{ end -}}
{{- end -}}

{{- define "dockge.env" -}}
- { name: DOCKGE_STACKS_DIR, value: {{ include "dockge.stacksDir" . | quote }} }
{{- with .Values.docker.host }}
- { name: DOCKER_HOST, value: {{ . | quote }} }
{{- end }}
{{- if .Values.enableConsole }}
- { name: DOCKGE_ENABLE_CONSOLE, value: "true" }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}

{{- define "dockge.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
