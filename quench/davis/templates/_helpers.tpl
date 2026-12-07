{{/* Every port Davis listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "davis.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 8080 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "davis.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "davis.env" -}}
- { name: ADMIN_LOGIN, value: {{ .Values.admin.login | quote }} }
- name: ADMIN_PASSWORD
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: admin-password }
- name: APP_SECRET
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: app-secret }
- { name: AUTH_METHOD, value: {{ .Values.authMethod | quote }} }
- { name: APP_TIMEZONE, value: {{ .Values.timezone | quote }} }
- { name: PUBLIC_CALENDARS_ENABLED, value: {{ .Values.publicCalendars | toString | quote }} }
- { name: INVITE_FROM_ADDRESS, value: {{ .Values.mailer.inviteFromAddress | quote }} }
- name: MAILER_DSN
  valueFrom:
    secretKeyRef: { name: {{ include "quench-common.fullname" . }}, key: mailer-dsn }
{{- if or .Values.database.url .Values.database.existingSecret }}
- { name: DATABASE_DRIVER, value: {{ .Values.database.driver | quote }} }
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ .Values.database.existingSecret | default (include "quench-common.fullname" .) }}
      key: {{ ternary .Values.database.existingSecretKey "database-url" (ne .Values.database.existingSecret "") }}
{{- end }}
{{- end -}}
