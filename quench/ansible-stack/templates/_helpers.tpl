{{/*
Common labels for the umbrella's own glue objects. The subcharts label their
own objects via quench-common; these helpers cover the resources this chart
templates directly (the shared-config Secret).
*/}}
{{- define "ansible-stack.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: ansible-stack
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end -}}

{{/* How Semaphore reaches Keycloak: the browser goes to the public address, Semaphore itself asks inside the cluster. */}}
{{- define "ansible-stack.providers" -}}
{{- $public := printf "https://%s/realms/ansible" .Values.global.ansible.signInHost }}
{{- $inside := printf "http://%s-keycloak:8080/realms/ansible/protocol/openid-connect" .Release.Name }}
{{- dict "keycloak" (dict "display_name" "Keycloak" "client_id" "semaphore" "client_secret_file" "/run/keycloak/client-secret"
      "redirect_url" (printf "https://%s/api/auth/oidc/keycloak/redirect" .Values.global.ansible.host)
      "scopes" (list "openid" "profile" "email") "username_claim" "preferred_username" "name_claim" "name" "email_claim" "email"
      "require_verified_email" true "return_via_state" true
      "endpoint" (dict "issuer" $public "auth" (printf "%s/protocol/openid-connect/auth" $public) "token" (printf "%s/token" $inside)
        "userinfo" (printf "%s/userinfo" $inside) "jwks" (printf "%s/certs" $inside) "algorithms" (list "RS256"))) | toJson -}}
{{- end -}}
