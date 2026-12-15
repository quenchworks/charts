{{- /* Called with dict "Values" "port" "resources" "node": the smb container and its liveness probe, shared by the controller and the node plugin. */ -}}
{{- define "csi-driver-smb.plugin" -}}
- name: smb
  image: {{ include "quench-common.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  args:
    - -v={{ .Values.logLevel }}
    - --nodeid=$(NODE_ID)
    - --endpoint=unix:///csi/csi.sock
    - --drivername={{ .Values.driverName }}
    {{- with .Values.defaultOnDeletePolicy }}
    - --default-ondelete-policy={{ . }}
    {{- end }}
    {{- range .Values.extraArgs }}
    - {{ . | quote }}
    {{- end }}
  env:
    - name: NODE_ID
      valueFrom: { fieldRef: { fieldPath: spec.nodeName } }
  # mount.cifs and Bidirectional propagation into the kubelet's directories need privileged.
  securityContext:
    privileged: true
    readOnlyRootFilesystem: true
  livenessProbe:
    httpGet: { host: localhost, path: /healthz, port: {{ .port }} }
    initialDelaySeconds: 30
    timeoutSeconds: 10
    periodSeconds: 30
    failureThreshold: 5
  volumeMounts:
    - { name: socket-dir, mountPath: /csi }
    {{- if .node }}
    # The share is staged under plugins/kubernetes.io/csi and bind-mounted into pods/, so the whole kubelet dir.
    - { name: kubelet-dir, mountPath: {{ trimSuffix "/" .Values.kubeletDir }}, mountPropagation: Bidirectional }
    {{- end }}
    - { name: tmp, mountPath: /tmp }
  resources:
    {{- toYaml .resources | nindent 4 }}
- name: liveness-probe
  image: "{{ .Values.livenessProbe.repository }}@{{ .Values.livenessProbe.digest }}"
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  args:
    - --csi-address=/csi/csi.sock
    - --probe-timeout=3s
    - --http-endpoint=localhost:{{ .port }}
    - --v=2
  volumeMounts:
    - { name: socket-dir, mountPath: /csi }
  resources:
    {{- toYaml .Values.sidecarResources | nindent 4 }}
{{- end -}}
