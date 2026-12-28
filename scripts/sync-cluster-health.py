#!/usr/bin/env python3
"""cluster-health-stack has the rules and dashboards of six single stacks. This copies them, or checks that they are equal.

  scripts/sync-cluster-health.py          copy
  scripts/sync-cluster-health.py --check  fail when a copy differs
"""
import json, pathlib, re, sys

Q = pathlib.Path(__file__).resolve().parent.parent / "quench"
OUT = Q / "cluster-health-stack" / "files"
GROUPS = {"workloads": "workload-stack", "cronjobs": "cronjob-stack", "scaling": "scaling-health-stack",
          "volumes": "volume-stack", "nodes": "node-health-stack", "api": "api-health-stack"}


def rules(group, stack):
    s = (Q / stack / "files" / "rules.yml").read_text()
    # one ClusterMonitoringDown (files/cluster.yml) stands for the alerts on a missing kube-state-metrics
    s, n = re.subn(r'(?:^ *#.*\n)*^      - alert: \w+MonitoringDown\n(?:        .*\n)*', lambda m: "" if "kube-state-metrics" in m[0] else m[0], s, flags=re.M)
    assert n == 1, f"{stack}: {n} MonitoringDown alerts"
    s = s.replace("no other alert of this stack can fire", "no other alert about the API can fire")
    assert "__" not in s or group, stack
    return s


def overview():
    """the first dashboard: what is wrong now, in total and for each group"""
    d = json.loads((Q / "api-health-stack/files/api.json").read_text())
    ds, stat, table = {"type": "prometheus", "uid": "prometheus"}, d["panels"][0], d["panels"][4]
    titles = {"workloads": "Workloads", "cronjobs": "CronJobs", "scaling": "Scaling and quotas", "volumes": "Volumes", "nodes": "Nodes", "api": "Kubernetes API"}
    panels = []
    for i, (group, stack) in enumerate(GROUPS.items()):
        names = "|".join(re.findall(r"- alert: (\w+)", rules(group, stack)))
        p = json.loads(json.dumps(stat))
        p.update(id=i + 1, title=titles[group], gridPos={"x": 4 * i, "y": 0, "w": 4, "h": 5}, links=[{"title": "Details", "url": f"/d/{group}"}],
                 targets=[{"datasource": ds, "expr": f'count(ALERTS{{alertstate="firing",alertname=~"{names}"}})', "refId": "A", "legendFormat": ""}])
        panels.append(p)
    p = json.loads(json.dumps(table))
    p.update(id=7, title="What is wrong now", description="Every active alert. The description of an alert says what to do: it is in the message of Alertmanager.", gridPos={"x": 0, "y": 5, "w": 24, "h": 16},
             targets=[{"datasource": ds, "expr": 'max by (alertname, severity, namespace, pod, workload, name, node, instance) (ALERTS{alertstate="firing"})', "refId": "A", "legendFormat": "", "format": "table", "instant": True}],
             transformations=[{"id": "organize", "options": {"excludeByName": {"Time": True, "Value": True}, "indexByName": {"alertname": 0, "severity": 1, "namespace": 2}, "renameByName": {"alertname": "Alert", "severity": "Severity", "namespace": "Namespace"}}}])
    panels.append(p)
    d.update(uid="cluster", title="Cluster health", tags=["cluster-health"], panels=panels)
    return d


def files():
    for group, stack in GROUPS.items():
        yield OUT / f"{group}.yml", rules(group, stack)
        dash, = (Q / stack / "files").glob("*.json")
        d = json.loads(dash.read_text())
        assert d["uid"] == group, (stack, d["uid"])
        yield OUT / f"{group}.json", dash.read_text()
    yield OUT / "cluster.json", json.dumps(overview(), indent=2) + "\n"
    yield OUT / "apiserver.yaml", (Q / "api-health-stack/files/scrape.yaml").read_text()


bad = 0
for path, want in files():
    if "--check" in sys.argv:
        if not path.exists() or path.read_text() != want:
            print(f"::error::{path.relative_to(Q.parent)} differs from its single stack: run scripts/sync-cluster-health.py")
            bad = 1
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(want)
if not bad:
    print("cluster-health-stack has the rules and dashboards of its six stacks")
sys.exit(bad)
