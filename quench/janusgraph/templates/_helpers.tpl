{{- define "janusgraph.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}{{ default (include "quench-common.fullname" .) .Values.serviceAccount.name }}{{- else -}}{{ default "default" .Values.serviceAccount.name }}{{- end -}}
{{- end -}}

{{- define "janusgraph.claimName" -}}
{{- default (printf "%s-data" (include "quench-common.fullname" .)) .Values.persistence.existingClaim -}}
{{- end -}}

{{- define "janusgraph.validate" -}}
{{- $s := .Values.storage -}}{{- $i := .Values.index -}}
{{- if not (has $s (list "berkeleyje" "cql" "inmemory")) -}}{{- fail (printf "storage must be berkeleyje, cql or inmemory, got %q" $s) -}}{{- end -}}
{{- if not (has $i (list "lucene" "elasticsearch" "none")) -}}{{- fail (printf "index must be lucene, elasticsearch or none, got %q" $i) -}}{{- end -}}
{{- if and (eq $i "lucene") (ne $s "berkeleyje") -}}{{- fail "index=lucene keeps its files on the pod's volume and needs storage=berkeleyje; use elasticsearch or none" -}}{{- end -}}
{{- if and (eq $s "cql") (not .Values.cql.hostname) -}}{{- fail "storage=cql needs cql.hostname" -}}{{- end -}}
{{- if and (eq $i "elasticsearch") (not .Values.elasticsearch.hostname) -}}{{- fail "index=elasticsearch needs elasticsearch.hostname" -}}{{- end -}}
{{- end -}}
