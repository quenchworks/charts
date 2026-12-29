{{/* =====================================================================
     Per-component naming + labels (server / worker). Two workloads run from the
     same image; each gets its own objects distinguished by the
     app.kubernetes.io/component dimension. Mirrors the quench/thanos layout.
   ===================================================================== */}}

{{/* Per-component fullname: "<release>-authentik-<component>". */}}
{{- define "authentik.componentFullname" -}}
{{- printf "%s-%s" (include "quench-common.fullname" .ctx) .component -}}
{{- end -}}

{{/* Common labels for a component. */}}
{{- define "authentik.componentLabels" -}}
{{ include "quench-common.labels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* Selector labels for a component (stable subset of componentLabels). */}}
{{- define "authentik.componentSelectorLabels" -}}
{{ include "quench-common.selectorLabels" .ctx }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* ServiceAccount name (one SA shared by both workloads). */}}
{{- define "authentik.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{/* Name of the shared config ConfigMap (non-secret AUTHENTIK_* env). */}}
{{- define "authentik.configMapName" -}}
{{- printf "%s-config" (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* Base URL authentik is reached on: config.baseUrl, else the first ingress host. Empty when neither is set, or
     when the user already passes AUTHENTIK_WEB__BASE_URL in config.extra. */}}
{{- define "authentik.baseUrl" -}}
{{- if hasKey .Values.config.extra "AUTHENTIK_WEB__BASE_URL" -}}
{{- else if .Values.config.baseUrl -}}
{{- tpl .Values.config.baseUrl . -}}
{{- else if and .Values.ingress.enabled .Values.ingress.hosts -}}
{{- printf "%s://%s" (ternary "https" "http" (not (empty .Values.ingress.tls))) (first .Values.ingress.hosts).host -}}
{{- end -}}
{{- end -}}

{{/* Name of the chart-managed Secret. An externally-managed Secret
     (secrets.existingSecret) wins over the chart-rendered one for the secret key. */}}
{{- define "authentik.secretName" -}}
{{- if .Values.secrets.existingSecret -}}{{ .Values.secrets.existingSecret }}{{- else -}}{{ include "quench-common.fullname" . }}{{- end -}}
{{- end -}}

{{- define "authentik.secretKeyName" -}}
{{- if .Values.secrets.existingSecret -}}{{ .Values.secrets.existingSecretKey }}{{- else -}}authentik-secret-key{{- end -}}
{{- end -}}

{{/* =====================================================================
     DATABASE resolution: bundled-PG -> external-PG. PostgreSQL is REQUIRED; the
     helpers fail with a clear message if neither mode resolves.
   ===================================================================== */}}
{{- define "authentik.postgres.host" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else -}}
{{- required "A PostgreSQL is REQUIRED: set postgresql.enabled=true (bundled) OR externalDatabase.host (external)." .Values.externalDatabase.host -}}
{{- end -}}
{{- end -}}

{{- define "authentik.postgres.port" -}}
{{- if .Values.postgresql.enabled -}}5432{{- else -}}{{ .Values.externalDatabase.port }}{{- end -}}
{{- end -}}

{{- define "authentik.postgres.database" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.database }}{{- else -}}{{ .Values.externalDatabase.database }}{{- end -}}
{{- end -}}

{{- define "authentik.postgres.username" -}}
{{- if .Values.postgresql.enabled -}}{{ .Values.postgresql.auth.username }}{{- else -}}{{ .Values.externalDatabase.username }}{{- end -}}
{{- end -}}

{{/* Secret + key the PostgreSQL password is sourced from.
     Bundled  => the postgresql subchart's OWN Secret "<release>-postgresql"
                 (key postgres-password); reading it directly avoids duplication.
     External w/ existingSecret => that Secret + its key.
     External w/o existingSecret => the chart's managed Secret. */}}
{{- define "authentik.postgres.secretName" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecret -}}
{{- else -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "authentik.postgres.secretKey" -}}
{{- if .Values.postgresql.enabled -}}
postgres-password
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecretPasswordKey -}}
{{- else -}}
db-password
{{- end -}}
{{- end -}}

{{/* =====================================================================
     REDIS resolution (precedence): bundled valkey -> bundled redis -> external.
     Redis is REQUIRED; enable AT MOST ONE bundled store (valkey wins if both set).
   ===================================================================== */}}
{{- define "authentik.redis.host" -}}
{{- if .Values.valkey.enabled -}}
{{- printf "%s-valkey" .Release.Name -}}
{{- else if .Values.redis.enabled -}}
{{- printf "%s-redis" .Release.Name -}}
{{- else -}}
{{- required "A Redis is REQUIRED: set valkey.enabled=true (recommended) OR redis.enabled=true (bundled) OR externalRedis.host (external)." .Values.externalRedis.host -}}
{{- end -}}
{{- end -}}

{{- define "authentik.redis.port" -}}
{{- if or .Values.valkey.enabled .Values.redis.enabled -}}6379{{- else -}}{{ .Values.externalRedis.port }}{{- end -}}
{{- end -}}

{{- define "authentik.redis.db" -}}
{{- if or .Values.valkey.enabled .Values.redis.enabled -}}0{{- else -}}{{ .Values.externalRedis.db }}{{- end -}}
{{- end -}}

{{/* Whether the Redis store needs a password. Both bundled stores ship auth ON, so
     they always need one. External is password-protected only when a password or
     existingSecret is supplied. */}}
{{- define "authentik.redis.hasPassword" -}}
{{- if or .Values.valkey.enabled .Values.redis.enabled -}}true
{{- else if or .Values.externalRedis.password .Values.externalRedis.existingSecret -}}true{{- end -}}
{{- end -}}

{{/* Secret + key the Redis password is sourced from. */}}
{{- define "authentik.redis.secretName" -}}
{{- if .Values.valkey.enabled -}}
{{- printf "%s-valkey" .Release.Name -}}
{{- else if .Values.redis.enabled -}}
{{- printf "%s-redis" .Release.Name -}}
{{- else if .Values.externalRedis.existingSecret -}}
{{- .Values.externalRedis.existingSecret -}}
{{- else -}}
{{- include "quench-common.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "authentik.redis.secretKey" -}}
{{- if .Values.valkey.enabled -}}
valkey-password
{{- else if .Values.redis.enabled -}}
redis-password
{{- else if .Values.externalRedis.existingSecret -}}
{{- .Values.externalRedis.existingSecretPasswordKey -}}
{{- else -}}
redis-password
{{- end -}}
{{- end -}}

{{/* =====================================================================
     Shared pod env for BOTH workloads: the secret key, the PostgreSQL wiring, and
     the Redis wiring. Authentik reads all of these as AUTHENTIK_* env vars. Passwords
     are pulled from the resolved Secret(s) via secretKeyRef (no plaintext duplication).
     Call with the root context: {{ include "authentik.backendEnv" . }}
   ===================================================================== */}}
{{- define "authentik.backendEnv" -}}
- name: AUTHENTIK_SECRET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "authentik.secretName" . }}
      key: {{ include "authentik.secretKeyName" . }}
- name: AUTHENTIK_POSTGRESQL__HOST
  value: {{ include "authentik.postgres.host" . | quote }}
- name: AUTHENTIK_POSTGRESQL__PORT
  value: {{ include "authentik.postgres.port" . | quote }}
- name: AUTHENTIK_POSTGRESQL__NAME
  value: {{ include "authentik.postgres.database" . | quote }}
- name: AUTHENTIK_POSTGRESQL__USER
  value: {{ include "authentik.postgres.username" . | quote }}
- name: AUTHENTIK_POSTGRESQL__PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "authentik.postgres.secretName" . }}
      key: {{ include "authentik.postgres.secretKey" . }}
- name: AUTHENTIK_REDIS__HOST
  value: {{ include "authentik.redis.host" . | quote }}
- name: AUTHENTIK_REDIS__PORT
  value: {{ include "authentik.redis.port" . | quote }}
- name: AUTHENTIK_REDIS__DB
  value: {{ include "authentik.redis.db" . | quote }}
{{- if include "authentik.redis.hasPassword" . }}
- name: AUTHENTIK_REDIS__PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "authentik.redis.secretName" . }}
      key: {{ include "authentik.redis.secretKey" . }}
{{- end }}
{{- end -}}

{{/* Init containers for server and worker: wait until PostgreSQL accepts TCP connections (authentik's bootstrap
     gives up after a fixed number of retries and exits, which a slow PostgreSQL in a busy cluster outlasts), then
     the user's own initContainers. Runs in the authentik image itself: bash's /dev/tcp, nothing extra to pull. */}}
{{- define "authentik.initContainers" -}}
initContainers:
  - name: wait-for-postgresql
    image: {{ include "quench-common.image" . }}
    imagePullPolicy: {{ .Values.image.pullPolicy }}
    securityContext:
      {{- include "quench-common.containerSecurityContext" . | nindent 6 }}
    command: ["bash", "-c"]
    args:
      - |
        for i in $(seq 1 150); do
          (exec 3<>/dev/tcp/{{ include "authentik.postgres.host" . }}/{{ include "authentik.postgres.port" . }}) 2>/dev/null && exit 0
          sleep 2
        done
        echo "PostgreSQL at {{ include "authentik.postgres.host" . }}:{{ include "authentik.postgres.port" . }} did not accept connections in 5 minutes"
        exit 1
    resources:
      requests: { cpu: 5m, memory: 16Mi }
      limits: { cpu: 100m, memory: 64Mi }
  {{- with .Values.initContainers }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- end -}}
