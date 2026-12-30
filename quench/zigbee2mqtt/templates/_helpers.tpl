{{/* Every port Zigbee2MQTT listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "zigbee2mqtt.ports" -}}
{{- $p := list -}}
{{- if .Values.frontend.enabled -}}
{{- $p = append $p (dict "name" "http" "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP") -}}
{{- end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "zigbee2mqtt.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "zigbee2mqtt.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "zigbee2mqtt.port" -}}
{{- if .Values.radio.device -}}
/dev/zigbee
{{- else -}}
{{- required "radio.address (tcp://host:port) or radio.device (a USB stick on the node) is required" .Values.radio.address -}}
{{- end -}}
{{- end -}}
