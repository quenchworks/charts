{{- /* The juicefs-plugin container's env, shared by the controller and the node plugin (upstream deploy/k8s.yaml). */ -}}
{{- define "juicefs-csi-driver.env" -}}
- { name: DRIVER_NAME, value: {{ .Values.driverName | quote }} }
- { name: JUICEFS_CSI_NODE_DS_NAME, value: {{ printf "%s-csi-node" (include "quench-common.fullname" .) | quote }} }
- name: NODE_NAME
  valueFrom: { fieldRef: { fieldPath: spec.nodeName } }
- name: JUICEFS_MOUNT_NAMESPACE
  valueFrom: { fieldRef: { fieldPath: metadata.namespace } }
- name: POD_NAME
  valueFrom: { fieldRef: { fieldPath: metadata.name } }
- { name: JUICEFS_MOUNT_PATH, value: {{ printf "%s/volume" (trimSuffix "/" .Values.hostDir) | quote }} }
- { name: JUICEFS_CONFIG_PATH, value: {{ printf "%s/config" (trimSuffix "/" .Values.hostDir) | quote }} }
# mount pods run this same image, so every FUSE mount uses the CE client built with it
- { name: JUICEFS_CE_MOUNT_IMAGE, value: {{ include "quench-common.image" . | quote }} }
{{- end -}}

{{- define "juicefs-csi-driver.hostVolumes" -}}
- name: jfs-dir
  hostPath: { path: {{ printf "%s/volume" (trimSuffix "/" .Values.hostDir) }}, type: DirectoryOrCreate }
- name: jfs-root-dir
  hostPath: { path: {{ printf "%s/config" (trimSuffix "/" .Values.hostDir) }}, type: DirectoryOrCreate }
- name: juicefs-config
  configMap: { name: {{ include "quench-common.fullname" . }}-config }
{{- end -}}

{{- define "juicefs-csi-driver.probe" -}}
livenessProbe:
  httpGet: { path: /healthz, port: healthz }
  initialDelaySeconds: 10
  periodSeconds: 10
  timeoutSeconds: 3
  failureThreshold: 5
{{- end -}}
