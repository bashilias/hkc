"""Add framework references to HKC's check report (EVD-3).

Usage: python3 -I frameworks-summary.py FRAMEWORKS_JSON < checks.json
FRAMEWORKS_JSON is hkc_frameworks (roles/hkc/vars/frameworks.yml). Prints
{"checks": [...], "frameworks": {...}}: every check with a "frameworks" object
(the references of all its controls) and per framework the requirements the
checks give evidence for, each with one result. See documentation/the-audit.md,
section "Framework references".
"""
import json
import re
import sys

mapping = json.loads(sys.argv[1])
report = json.load(sys.stdin)
names = list(mapping["frameworks"])


def natural(ref):
    # "6.10" after "6.9", "A.8.24" after "A.8.3".
    return [int(p) if p.isdigit() else p for p in re.split(r"(\d+)", ref)]


# tools/check-frameworks.py makes sure every control a check names is in the
# mapping. A requirement is as good as its weakest check: one failure fails
# it and "operator" is never counted as a pass (EVD-6). Any other result
# counts as a failure, so a result added later cannot pass by accident.
rank = {"pass": 0, "operator": 1}
results = {f: {} for f in names}
for check in report["checks"]:
    refs = {f: set() for f in names}
    for control in check["controls"]:
        for f in names:
            refs[f].update(mapping["controls"].get(control, {}).get(f, []))
    check["frameworks"] = {f: sorted(refs[f], key=natural) for f in names}
    result = check["result"] if check["result"] in rank else "fail"
    for f in names:
        for ref in refs[f]:
            old = results[f].get(ref, "pass")
            results[f][ref] = max(old, result, key=lambda r: rank.get(r, 2))

summary = {}
for f in names:
    got = results[f]
    summary[f] = {
        "name": mapping["frameworks"][f]["name"],
        "requirements": len(got),
        "pass": sum(r == "pass" for r in got.values()),
        "fail": sum(r == "fail" for r in got.values()),
        "operator": sum(r == "operator" for r in got.values()),
        "results": {ref: got[ref] for ref in sorted(got, key=natural)},
    }
    if "benchmark" in mapping["frameworks"][f]:
        summary[f]["benchmark"] = mapping["frameworks"][f]["benchmark"]
print(json.dumps({"checks": report["checks"], "frameworks": summary}))
