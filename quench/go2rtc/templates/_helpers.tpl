{{/* The ports of go2rtc, as {name, port, servicePort, protocol}: container, Services and NetworkPolicy. */}}
{{- define "go2rtc.ports" -}}
{{- toJson (list
  (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 1984 "servicePort" (int .Values.service.port) "protocol" "TCP")
  (dict "name" "rtsp" "port" 8554 "servicePort" (int .Values.service.rtspPort) "protocol" "TCP")
  (dict "name" "webrtc-tcp" "port" 8555 "servicePort" (int .Values.webrtc.service.port) "protocol" "TCP" "media" true)
  (dict "name" "webrtc-udp" "port" 8555 "servicePort" (int .Values.webrtc.service.port) "protocol" "UDP" "media" true)) -}}
{{- end -}}

{{- define "go2rtc.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "go2rtc.config" -}}
{{- $api := dict "local_auth" true }}
{{- if include "quench-common.tls.enabled" . }}
{{- $api = merge $api (dict "listen" "" "tls_listen" ":1984" "tls_cert" "/tls/tls.crt" "tls_key" "/tls/tls.key") }}
{{- end }}
{{- $c := dict "api" $api "exec" (dict "allow_paths" (list "ffmpeg")) "echo" (dict "allow_paths" (list "ffmpeg")) }}
{{- with .Values.webrtc.candidates }}{{ $_ := set $c "webrtc" (dict "candidates" .) }}{{ end }}
{{- with .Values.streams }}{{ $_ := set $c "streams" . }}{{ end }}
{{- toYaml (mergeOverwrite $c (deepCopy .Values.config)) }}
{{- end -}}
