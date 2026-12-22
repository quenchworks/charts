{{/* repository@digest, or repository:tag when the digest is emptied to run your own image. */}}
{{- define "longhorn.ref" -}}
{{- if .digest -}}{{ .repository }}@{{ .digest }}{{- else -}}{{ .repository }}:{{ required "set a tag when digest is empty" .tag }}{{- end -}}
{{- end -}}

{{/* Scheduling fields shared by every pod this chart creates. Call with (list $ .Values.<component>). */}}
{{- define "longhorn.pod" -}}
{{- $root := index . 0 -}}{{- $c := index . 1 -}}
{{- with $root.Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $root.Values.priorityClassName }}
priorityClassName: {{ . }}
{{- end }}
{{- with $c.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $c.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $c.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
