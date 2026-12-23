{{- define "kueue.config" -}}
{{- toYaml (mergeOverwrite (fromYaml (.Files.Get "files/controller-config.yaml")) (deepCopy .Values.config)) -}}
{{- end -}}
