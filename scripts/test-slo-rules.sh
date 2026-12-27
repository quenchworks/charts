#!/usr/bin/env bash
# Runs the rules of slo-stack against simulated weeks with promtool, from the Prometheus image that the chart installs.
set -euo pipefail
chart=quench/slo-stack; d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
cat > "$d/values.yaml" <<'Y'
objectives:
  - { name: shop, percent: 99, failed: 'rate(req{app="shop",code="500"}[5m])', all: 'rate(req{app="shop"}[5m])' }
Y
helm template t "$chart" -f "$d/values.yaml" -s templates/config.yaml > "$d/cm.yaml"
python3 - "$d" <<'P'
import sys, yaml
d = sys.argv[1]
cm = next(x for x in yaml.safe_load_all(open(d + "/cm.yaml")) if x["metadata"]["name"] == "slo-stack-rules")
for f in ("slo.yml", "objectives.yml"): open(f"{d}/{f}", "w").write(cm["data"][f])
D, H = 1440, 60
def case(name, series, *checks):  # check: minute, alerts that are active then
    alerts = ["BudgetBurnsFast", "BudgetBurnsSlowly", "BudgetSpent", "ObjectiveHasNoData"]
    return {"name": name, "interval": "1m", "input_series": [{"series": f'req{{app="shop",code="{c}"}}', "values": v} for c, v in series],
            "promql_expr_test": [{"eval_time": f"{m}m", "expr": f'count by (alertname) (ALERTS{{alertstate="firing"}})',
                                  "exp_samples": [{"labels": f'{{alertname="{a}"}}', "value": 1} for a in alerts if a in want]} for m, want in checks]}
def bad(before, minutes, per_min, after): return f"0x{before} {per_min}+{per_min}x{minutes - 1} {per_min * minutes}x{after}"
# 100 good requests a minute. 1% may fail, so 1 a minute has burn rate 1.
tests = [
    case("nothing fails, and no failed request was ever counted", [("200", f"0+100x{4 * D}")], (4 * D - 5, [])),
    case("fails half as often as it may", [("200", f"0+200x{4 * D}"), ("500", f"0+1x{4 * D}")], (4 * D - 5, [])),
    case("everything fails for an hour, then it is repaired", [("200", f"0+100x{3 * D}"), ("500", bad(2 * D, H, 100, D))],
         (2 * D - 1, []), (2 * D + 20, ["BudgetBurnsFast"]), (2 * D + H + 45, ["BudgetBurnsSlowly", "BudgetSpent"]), (3 * D - 1, ["BudgetSpent"])),
    case("2 of 100 fail, day after day", [("200", f"0+98x{5 * D}"), ("500", f"0+2x{5 * D}")], (4 * D, ["BudgetBurnsSlowly", "BudgetSpent"])),
    case("4 failed requests on a quiet service", [("200", f"0+1x{2 * D}"), ("500", bad(D, 4, 1, D - 10))], (D + 6, []), (2 * D - 20, [])),
    case("the service is gone", [("200", f"0+100x{D} _x{H}")], (D - 1, []), (D + 30, ["ObjectiveHasNoData"])),
    case("no visitors at night is no missing data", [("200", f"0+100x{D} {100 * D}x{D}")], (2 * D - 5, [])),
]
yaml.safe_dump({"rule_files": ["slo.yml", "objectives.yml"], "evaluation_interval": "1m", "group_eval_order": ["slo-shop", "slo-stack-burn", "slo-stack"], "tests": tests}, open(d + "/test.yml", "w"))
P
img="$(helm template t "$chart" | grep -o 'ghcr.io/quenchworks/images/prometheus@sha256:[0-9a-f]*' | sort -u)"
chmod -R a+rX "$d"
docker run --rm --network none -v "$d:/t:ro" -w /t --tmpfs /tmp:rw,mode=1777 --entrypoint promtool "$img" test rules test.yml
