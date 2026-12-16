{{/* The router port, the only one outside the pod: as {name, port, servicePort, protocol}. */}}
{{- define "druid.ports" -}}
{{- toJson (list (dict "name" "http" "port" 8888 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{/* The processes, in start order, with their ports. */}}
{{- define "druid.roles" -}}
{{- toJson (list (dict "name" "coordinator" "port" 8081) (dict "name" "broker" "port" 8082) (dict "name" "historical" "port" 8083) (dict "name" "indexer" "port" 8091) (dict "name" "router" "port" 8888)) -}}
{{- end -}}

{{/* The Secret holding the admin and internal passwords. */}}
{{- define "druid.secretName" -}}
{{- .Values.auth.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/* runtime.properties for one process (dict "ctx" . "role" name "port" n): role defaults, then the chart's
     settings, then .Values.properties, then .Values.<role>.properties. */}}
{{- define "druid.properties" -}}
{{- $v := .ctx.Values -}}
{{- $r := .role -}}
{{- $p := dict "druid.service" (printf "druid/%s" $r) "druid.host" "localhost" "druid.plaintextPort" (toString .port) "druid.zk.service.host" "localhost:2181" -}}
{{- if eq $r "coordinator" -}}
{{- $_ := merge $p (dict "druid.coordinator.startDelay" "PT10S" "druid.coordinator.period" "PT5S" "druid.manager.segments.pollDuration" "PT5S" "druid.coordinator.asOverlord.enabled" "true" "druid.coordinator.asOverlord.overlordService" "druid/overlord" "druid.indexer.queue.startDelay" "PT5S" "druid.indexer.storage.type" "metadata") -}}
{{- else if eq $r "broker" -}}
{{- $_ := merge $p (dict "druid.server.http.numThreads" "6" "druid.broker.http.numConnections" "5" "druid.broker.http.maxQueuedBytes" "5MiB" "druid.processing.buffer.sizeBytes" "50MiB" "druid.processing.numMergeBuffers" "2" "druid.broker.cache.useCache" "false" "druid.broker.cache.populateCache" "false") -}}
{{- else if eq $r "historical" -}}
{{- $_ := merge $p (dict "druid.server.http.numThreads" "6" "druid.processing.buffer.sizeBytes" "50MiB" "druid.processing.numMergeBuffers" "2" "druid.processing.numThreads" "1" "druid.segmentCache.locations" (toJson (list (dict "path" "/var/lib/druid/segment-cache" "maxSize" $v.historical.segmentCacheSize))) "druid.historical.cache.useCache" "true" "druid.historical.cache.populateCache" "true" "druid.cache.type" "caffeine" "druid.cache.sizeInBytes" "50MiB") -}}
{{- else if eq $r "indexer" -}}
{{- $_ := merge $p (dict "druid.worker.capacity" "2" "druid.indexer.task.baseTaskDir" "/var/lib/druid/task" "druid.server.http.numThreads" "6" "druid.processing.buffer.sizeBytes" "25MiB" "druid.processing.numMergeBuffers" "2" "druid.processing.numThreads" "1") -}}
{{- else if eq $r "router" -}}
{{- /* numMaxThreads: sized from the CPU count by default, which leaves the management proxy 2 threads under a 1-CPU limit and the router fails to start */ -}}
{{- $_ := merge $p (dict "druid.router.http.numConnections" "25" "druid.router.http.readTimeout" "PT5M" "druid.router.http.numMaxThreads" "50" "druid.server.http.numThreads" "50" "druid.router.defaultBrokerServiceName" "druid/broker" "druid.router.coordinatorServiceName" "druid/coordinator" "druid.router.managementProxy.enabled" "true" "druid.global.http.numMaxThreads" "20") -}}
{{- end -}}
{{- $ext := $v.extensions -}}
{{- if $v.auth.enabled -}}
{{- $ext = append $ext "druid-basic-security" | uniq -}}
{{- $_ := set $p "druid.auth.authenticatorChain" (toJson (list "basic")) -}}
{{- $_ := set $p "druid.auth.authenticator.basic.type" "basic" -}}
{{- $_ := set $p "druid.auth.authenticator.basic.initialAdminPassword" (toJson (dict "type" "environment" "variable" "DRUID_ADMIN_PASSWORD")) -}}
{{- $_ := set $p "druid.auth.authenticator.basic.initialInternalClientPassword" (toJson (dict "type" "environment" "variable" "DRUID_INTERNAL_PASSWORD")) -}}
{{- $_ := set $p "druid.auth.authenticator.basic.credentialsValidator.type" "metadata" -}}
{{- $_ := set $p "druid.auth.authenticator.basic.skipOnFailure" "false" -}}
{{- $_ := set $p "druid.auth.authenticator.basic.authorizerName" "basic" -}}
{{- $_ := set $p "druid.escalator.type" "basic" -}}
{{- $_ := set $p "druid.escalator.internalClientUsername" "druid_system" -}}
{{- $_ := set $p "druid.escalator.internalClientPassword" (toJson (dict "type" "environment" "variable" "DRUID_INTERNAL_PASSWORD")) -}}
{{- $_ := set $p "druid.escalator.authorizerName" "basic" -}}
{{- $_ := set $p "druid.auth.authorizers" (toJson (list "basic")) -}}
{{- $_ := set $p "druid.auth.authorizer.basic.type" "basic" -}}
{{- end -}}
{{- $_ := set $p "druid.extensions.loadList" (toJson $ext) -}}
{{- range $k, $val := $v.properties }}{{ $_ := set $p $k (toString $val) }}{{ end -}}
{{- range $k, $val := (index $v $r).properties }}{{ $_ := set $p $k (toString $val) }}{{ end -}}
{{- range $k := keys $p | sortAlpha }}
{{ $k }}={{ index $p $k }}
{{- end }}
{{- end -}}
