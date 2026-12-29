{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "lubelogger.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "lubelogger.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* The Secret with the login, or nothing. An upgrade of a release without that Secret stays as it is, unless
     auth.password asks for a login: somebody may have made one in LubeLogger. */}}
{{- define "lubelogger.loginSecret" -}}
{{- $name := include "quench-common.fullname" . -}}
{{- if .Values.auth.existingSecret -}}
{{- .Values.auth.existingSecret -}}
{{- else if and .Values.auth.enabled (or .Release.IsInstall .Values.auth.password (lookup "v1" "Secret" .Release.Namespace $name)) -}}
{{- $name -}}
{{- end -}}
{{- end -}}

{{/* Settings (the image sets the port and HOME=/App/data). */}}
{{- define "lubelogger.env" -}}
{{- with .Values.externalDatabase.existingSecret }}
- name: POSTGRES_CONNECTION
  valueFrom:
    secretKeyRef: { name: {{ . }}, key: connection }
{{- end }}
{{- if include "lubelogger.loginSecret" . }}
# files win over the settings that LubeLogger saves on its volume; environment variables do not
- { name: LUBELOGGER_SECRETS_PATH, value: /run/lubelogger }
{{- end }}
{{- range $k, $v := .Values.settings }}
- { name: {{ $k }}, value: {{ tpl (toString $v) $ | quote }} }
{{- end }}
{{- end -}}
