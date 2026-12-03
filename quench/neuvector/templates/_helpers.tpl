{{/*
NeuVector finds its ServiceAccounts, RBAC, Secrets and webhook Services by fixed names (5.7.0:
controller/resource/kubernetes_resource.go:86-145 and :254-255, kubernetes_rbac.go:138-149), so those
names are literal in the templates; one release per namespace.
*/}}
{{- define "neuvector.image" -}}
{{- printf "%s@%s" .repository .digest -}}
{{- end -}}

{{- define "neuvector.labels" -}}
{{ include "quench-common.labels" .ctx }}
app: {{ .app }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "neuvector.selector" -}}
app: {{ .app }}
{{- end -}}

{{/* The controller cluster address every component joins (the headless Service). */}}
{{- define "neuvector.joinAddr" -}}
{{- printf "neuvector-svc-controller.%s" .Release.Namespace -}}
{{- end -}}

{{- define "neuvector.podIPEnv" -}}
- name: CLUSTER_JOIN_ADDR
  value: {{ include "neuvector.joinAddr" . }}
- name: CLUSTER_ADVERTISED_ADDR
  valueFrom: { fieldRef: { fieldPath: status.podIP } }
- name: CLUSTER_BIND_ADDR
  valueFrom: { fieldRef: { fieldPath: status.podIP } }
{{- end -}}

{{/* Internal gRPC/consul TLS: one chart-generated CA and certificate, the same in every component, mounted where
     NeuVector looks for its built-in pair. Upstream's AUTO_INTERNAL_CERT mode instead waits for a cert-upgrader
     CronJob (plus lease, init container and RBAC) to fill neuvector-internal-certs; without it the controller
     never turns Ready. */}}
{{- define "neuvector.internalCertMounts" -}}
- { name: internal-cert, mountPath: /etc/neuvector/certs/internal/cert.key, subPath: tls.key, readOnly: true }
- { name: internal-cert, mountPath: /etc/neuvector/certs/internal/cert.pem, subPath: tls.crt, readOnly: true }
- { name: internal-cert, mountPath: /etc/neuvector/certs/internal/ca.cert, subPath: ca.crt, readOnly: true }
{{- end -}}

{{- define "neuvector.internalCertVolume" -}}
- name: internal-cert
  secret: { secretName: neuvector-internal-cert }
{{- end -}}
