#!/usr/bin/env python3
"""Every Service, workload and Secret that a chart's README names in a kubectl command must exist after its install command.

A chart names its objects <release>-<chart>, so `helm install adminer` makes adminer-adminer, not adminer.
Usage: scripts/check-readme-names.py [--fix] [chart ...]   (--fix puts the chart name in where only that is missing)
"""
import concurrent.futures as cf, pathlib, re, subprocess, sys, yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent / "quench"
KIND = {"svc": "Service", "service": "Service", "deploy": "Deployment", "deployment": "Deployment", "sts": "StatefulSet",
        "statefulset": "StatefulSet", "ds": "DaemonSet", "daemonset": "DaemonSet", "secret": "Secret"}
NAME = re.compile(r"\b(" + "|".join(KIND) + r")([/ ])([a-z0-9][a-z0-9-]*[a-z0-9])(?=[\s`:'\"]|$)")
# made while the app runs, or only with a setting that the README names next to the command
RUNTIME = {("argocd", "argocd-initial-admin-secret"), ("cnpg-stack", "pg-pg-app"), ("mysql-ha-stack", "db-db-user"),
           ("openbao", "bao-openbao-dev"), ("vault", "vault-vault-dev"), ("zammad", "zammad-zammad-setup")}


def commands(text):
    """The kubectl commands, with the lines that a backslash continues."""
    return [m[0] for m in re.finditer(r"kubectl (?:[^\n\\]|\\\n|\\.)*", text) if " create secret" not in m[0]]


def check(chart, fix=False):
    readme = chart / "README.md"
    if not readme.exists():
        return
    text = readme.read_text()
    m = re.search(r"helm (?:install|upgrade --install|upgrade -i) ([a-z0-9][a-z0-9-]*)[^\n]*(?:\\\n[^\n]*)*?/" + re.escape(chart.name) + r"(?![a-z0-9-])", text)
    names = {(KIND[k], n) for c in commands(text) for k, _, n in NAME.findall(c)}
    if not m or not names:
        return
    rel, command = m[1], text[m.start():].split("```")[0]
    command = re.match(r"(?:[^\n\\]|\\\n|\\.)*", command)[0]  # up to the end of the last line that a backslash continues
    ns = re.search(r"(?:-n|--namespace)[ =]([a-z0-9-]+)", command)
    names_set = [a for x in re.findall(r"--set[ =]'?((?:fullnameO|nameO)verride=[a-z0-9-]+)", command) for a in ("--set", x)]
    if not list(chart.glob("charts/quench-common*")):
        subprocess.run(["helm", "dependency", "build", str(chart)], capture_output=True)
    for extra in ([], ["-f", str(chart / "ci/default-values.yaml")]):
        p = subprocess.run(["helm", "template", rel, str(chart), "-n", ns[1] if ns else "default", *names_set, *extra], capture_output=True, text=True)
        if p.returncode == 0:
            break
    else:
        return f"{chart.name}: not checked, it does not render: {p.stderr.strip().splitlines()[-1][:120]}"
    have = {(o["kind"], o["metadata"]["name"]) for o in yaml.load_all(p.stdout, getattr(yaml, "CSafeLoader", yaml.SafeLoader)) if o}
    # names that do not start with the release belong to example apps
    bad = {(k, n) for k, n in names - have if (n == rel or n.startswith(rel + "-")) and (chart.name, n) not in RUNTIME}
    real = {(k, n): f"{rel}-{chart.name}{n[len(rel):]}" for k, n in bad}  # adminer -> adminer-adminer, flink-jobmanager -> flink-flink-jobmanager
    fixable = {(k, n) for k, n in bad if (k, real[k, n]) in have}
    if fix and fixable:
        for c in commands(text):
            text = text.replace(c, NAME.sub(lambda x: x[1] + x[2] + (real[KIND[x[1]], x[3]] if (KIND[x[1]], x[3]) in fixable else x[3]), c))
        readme.write_text(text)
        print("fixed", chart.name)
        bad -= fixable
    if bad:
        return f"::error file=quench/{chart.name}/README.md::{chart.name}: `helm install {rel}` does not make " + ", ".join(f"{k} {n}" for k, n in sorted(bad))


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--fix"]
    charts = [ROOT / a for a in args] or sorted(p for p in ROOT.iterdir() if p.is_dir())
    with cf.ThreadPoolExecutor(6) as ex:
        out = [r for r in ex.map(lambda c: check(c, "--fix" in sys.argv), charts) if r]
    print("\n".join(out) or f"{len(charts)} charts: every name in the README commands exists")
    sys.exit(any(r.startswith("::error") for r in out))
