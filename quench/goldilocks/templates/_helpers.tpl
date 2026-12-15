{{/* The Kubernetes objects a component may read: Goldilocks finds each pod's owning workload. */}}
{{- define "goldilocks.workloadRules" -}}
- apiGroups: [apps]
  resources: [deployments, statefulsets, daemonsets, replicasets]
  verbs: [{{ . }}]
- apiGroups: [batch]
  resources: [cronjobs, jobs]
  verbs: [{{ . }}]
- apiGroups: ['']
  resources: [namespaces, pods]
  verbs: [{{ . }}]
- apiGroups: [argoproj.io]
  resources: [rollouts]
  verbs: [{{ . }}]
{{- end -}}
