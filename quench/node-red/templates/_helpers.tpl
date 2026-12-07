{{/* Every port Node-RED listens on, as {name, port, servicePort, protocol}: container, Service and NetworkPolicy. */}}
{{- define "nodered.ports" -}}
{{- toJson (list (dict "name" (ternary "https" "http" (eq (include "quench-common.tls.enabled" .) "true")) "port" 1880 "servicePort" (int .Values.service.port) "protocol" "TCP")) -}}
{{- end -}}

{{- define "nodered.pvcName" -}}
{{- .Values.persistence.existingClaim | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{- define "nodered.secretName" -}}
{{- .Values.admin.existingSecret | default (include "quench-common.fullname" .) -}}
{{- end -}}

{{/*
settings.js. The admin password arrives as an env var from the Secret and is hashed at start with Node-RED's
own bcryptjs, so neither the chart nor the ConfigMap holds a hash. Runtime module installs stay off: the image
has no npm (see the image recipe); add nodes by mounting them under /data/node_modules.
*/}}
{{- define "nodered.settings" -}}
const fs = require("fs");
const bcrypt = require("/app/node_modules/bcryptjs");
const tls = {{ eq (include "quench-common.tls.enabled" .) "true" }};
module.exports = {
  uiPort: 1880,
  flowFile: "flows.json",
  credentialSecret: process.env.NODE_RED_CREDENTIAL_SECRET,
  adminAuth: {
    type: "credentials",
    users: [{
      username: process.env.NODE_RED_ADMIN_USER,
      password: bcrypt.hashSync(process.env.NODE_RED_ADMIN_PASSWORD, 10),
      permissions: "*"
    }]
  },
  https: tls ? () => ({ key: fs.readFileSync("/tls/tls.key"), cert: fs.readFileSync("/tls/tls.crt") }) : undefined,
  httpsRefreshInterval: tls ? 12 : undefined,
  requireHttps: tls,
  externalModules: {
    autoInstall: false,
    palette: { allowInstall: false, allowUpdate: false, allowUpload: false },
    modules: { allowInstall: false }
  },
  diagnostics: { enabled: false, ui: false },
  telemetry: { enabled: false },
  logging: { console: { level: {{ .Values.logLevel | quote }}, metrics: false, audit: false } },
  functionExternalModules: false,
  ...{{ toJson .Values.settings }}
};
{{- end -}}
