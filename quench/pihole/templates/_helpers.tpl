{{/* Every port the server listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "pihole.ports" -}}
{{- toJson (list
  (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")
  (dict "name" "dns-udp" "port" 5353 "servicePort" (int .Values.service.dnsPort) "protocol" "UDP")
  (dict "name" "dns-tcp" "port" 5353 "servicePort" (int .Values.service.dnsPort) "protocol" "TCP")) -}}
{{- end -}}

{{- define "pihole.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "pihole.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}
