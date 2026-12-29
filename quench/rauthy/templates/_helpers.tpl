{{- define "rauthy.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "rauthy.secretName" -}}
{{- .Values.secrets.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* The address people open, without a trailing slash. */}}
{{- define "rauthy.publicUrl" -}}
{{- $u := .Values.publicUrl | default (printf "http://localhost:%v" .Values.service.port) | trimSuffix "/" -}}
{{- if not (regexMatch "^https?://[^/:]+(:[0-9]+)?$" $u) -}}
{{- fail (printf "publicUrl %q: give scheme and host only, e.g. https://auth.example.com (Rauthy adds /auth/v1)" $u) -}}
{{- end -}}
{{- $u -}}
{{- end -}}

{{/* Everything Rauthy derives from the address, under the settings so that those win. */}}
{{- define "rauthy.env" -}}
{{- $u := urlParse (include "rauthy.publicUrl" .) -}}
{{- $host := regexReplaceAll ":[0-9]+$" $u.host "" -}}
{{- $https := eq $u.scheme "https" -}}
{{- $env := dict
    "LISTEN_SCHEME" "http"
    "PUB_URL" $u.host
    "PROXY_MODE" (toString $https)
    "RP_ID" $host
    "RP_ORIGIN" (printf "%s://%s" $u.scheme (ternary $u.host (printf "%s:%s" $host (ternary "443" "80" $https)) (contains ":" $u.host)))
    "HQL_NODE_ID" "1"
    "HQL_NODES" "1 localhost:8100 localhost:8200"
    "HQL_DATA_DIR" "/app/data"
    "BOOTSTRAP_ADMIN_EMAIL" .Values.admin.email
    "RAUTHY_ADMIN_EMAIL" .Values.admin.email
    "HTTP_WORKERS" "2" -}}
{{- if $https -}}{{- $_ := set $env "TRUSTED_PROXIES" (join "\n" .Values.trustedProxies) -}}{{- end -}}
{{- range $k, $v := .Values.settings }}{{- $_ := set $env $k (toString $v) -}}{{- end -}}
{{- range $k, $v := $env }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end -}}
{{- end -}}
