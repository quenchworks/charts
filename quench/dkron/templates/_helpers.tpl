{{- define "dkron.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* The gossip and RPC flags that servers and agents share: every server's own DNS name, from the headless Service. */}}
{{- define "dkron.joinArgs" -}}
{{- $name := include "quench-common.fullname" . -}}
- --retry-interval=5s
- --log-level={{ .Values.logLevel }}
{{- range $i := until (int .Values.replicaCount) }}
- --retry-join={{ $name }}-{{ $i }}.{{ $name }}-headless:8946
{{- end }}
{{- end -}}

{{- define "dkron.env" -}}
- name: DKRON_ENCRYPT
  valueFrom:
    secretKeyRef:
      name: {{ .Values.gossip.existingSecret | default (include "quench-common.fullname" .) }}
      key: encrypt
- name: TZ
  value: {{ .Values.timezone | quote }}
{{- range $k, $v := .Values.settings }}
- name: {{ $k }}
  value: {{ $v | quote }}
{{- end }}
{{ include "quench-common.extraEnvVars" . }}
{{- end -}}

{{- define "dkron.peerPorts" -}}
- name: serf
  containerPort: 8946
  protocol: TCP
- name: serf-udp
  containerPort: 8946
  protocol: UDP
- name: rpc
  containerPort: 6868
  protocol: TCP
{{- end -}}
