{{/* Selector labels for one component (indexer, manager). */}}
{{- define "wazuh.selectorLabels" -}}
{{ include "quench-common.selectorLabels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "wazuh.secretName" -}}
{{- default (include "quench-common.fullname" .) .Values.secrets.existingSecret -}}
{{- end -}}

{{- define "wazuh.indexerName" -}}{{ include "quench-common.fullname" . }}-indexer{{- end -}}
{{- define "wazuh.managerName" -}}{{ include "quench-common.fullname" . }}-manager{{- end -}}

{{/* Every name the indexer is reached by: the Service, the pod's headless name, and loopback (OpenSearch's own
discovery dials 127.0.0.1 on the transport port and verifies the certificate there too). */}}
{{- define "wazuh.indexerDNS" -}}
{{- $n := include "wazuh.indexerName" . -}}
{{- $ns := .Release.Namespace -}}
{{- list $n (printf "%s.%s" $n $ns) (printf "%s.%s.svc" $n $ns) (printf "%s.%s.svc.cluster.local" $n $ns) (printf "%s-0.%s-headless" $n $n) (printf "%s-0.%s-headless.%s.svc" $n $n $ns) "localhost" | toJson -}}
{{- end -}}

{{/* The manager's Service names, as the resolver's SAN list (comma-separated DNS:name). */}}
{{- define "wazuh.managerSans" -}}
{{- $n := include "wazuh.managerName" . -}}
{{- $ns := .Release.Namespace -}}
{{- $s := list (printf "DNS:%s" $n) (printf "DNS:%s.%s" $n $ns) (printf "DNS:%s.%s.svc" $n $ns) (printf "DNS:%s.%s.svc.cluster.local" $n $ns) -}}
{{- with .Values.manager.certSans }}{{ $s = append $s . }}{{ end -}}
{{- join "," $s -}}
{{- end -}}
