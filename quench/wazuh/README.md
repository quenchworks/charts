# wazuh

Wazuh 5.0 SIEM and XDR on Kubernetes: the **indexer** (an OpenSearch fork with the Wazuh plugins and engine) and the
**manager** (agent listener, enrollment, analysis engine, cluster daemon and the Server API). Both images are
CVE-gated at build, cosign-signed and pinned by digest. The Wazuh dashboard is not in this chart yet: its 5.0.0
browser bundles carry library versions we cannot fix by package swaps (quenchworks/images#316).

```sh
helm install wazuh oci://ghcr.io/quenchworks/charts/wazuh
```

## What the chart sets up

| Piece | How |
|---|---|
| Passwords | `admin`, `kibanaserver` and `wazuh-manager` (indexer users) and the Server API's `wazuh` user, generated on install. |
| PKI | One CA (10 years) signs the indexer's node certificate, the `admin` client certificate and the manager's connector pair. The manager issues its own agent-listener and API certificates from the same CA on first start. |
| Kept across upgrades | The chart reads its Secret back and reuses every value. The Secret has `helm.sh/resource-policy: keep`, so an uninstall leaves it beside the volumes it matches. |
| Indexer | One node, single-node discovery, security plugin on. Its security index is built from the chart's passwords on the first start. |
| Manager | Starts as root, as upstream requires, with every capability dropped except CHOWN, DAC_OVERRIDE, FOWNER, SETUID, SETGID and KILL. Its daemons run as uid 101. Read-only root filesystem; everything it writes is on its volume. |

## Values

| Key | Default | Meaning |
|---|---|---|
| `secrets.existingSecret` | `""` | Your own Secret instead of the generated one. It needs `admin-password`, `manager-password`, `kibanaserver-password`, `api-password`, `ca.crt`, `ca.key`, `indexer.crt`, `indexer.key`, `admin.crt`, `admin.key`, `connector.crt`, `connector.key`. The indexer certificate needs CN `indexer`, the admin certificate CN `admin`, and every leaf an explicit `CA:FALSE`. |
| `indexer.heapSize` | `1g` | JVM heap. Give the container about twice this as its memory limit. |
| `indexer.persistence.size` | `20Gi` | Index data. |
| `indexer.engine.enabled` | `true` | The Wazuh engine beside OpenSearch. |
| `manager.service.type` | `ClusterIP` | Agents connect to 1514 and enroll on 1515. Use `LoadBalancer` or `NodePort` for agents outside the cluster. |
| `manager.certSans` | `""` | Extra names on the agent-listener and API certificates, as `DNS:name,IP:address`. Set it before the first install: the manager issues these certificates once. |
| `manager.persistence.size` | `10Gi` | Queues, logs, the agent database and the manager's configuration. |

## First login

```sh
kubectl get secret wazuh-wazuh -o jsonpath='{.data.api-password}' | base64 -d
kubectl port-forward svc/wazuh-wazuh-manager 55000:55000
curl -k -u wazuh:<password> -X POST https://127.0.0.1:55000/security/user/authenticate
```

Agents need the CA bundle at `/etc/wazuh-manager/certs/root-ca.pem` in the manager pod.

## Changing a password later

The indexer reads its users from the chart only when its security index is first created. To change one later, use
the Wazuh or OpenSearch security API (or `securityadmin` with the admin certificate), then update the Secret so the
manager and later installs match.
