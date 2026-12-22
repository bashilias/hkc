"""Summarise kube-bench's JSON (stdin) against HKC's published exceptions.

Usage: python3 -I kube-bench-summary.py EXCEPTIONS_JSON... < kube-bench.json
Each EXCEPTIONS_JSON maps a test number to {"reason": ..., "allowed": [REGEX,
...]}; several sets are merged. A failed test is excepted only if every line of
its findings that says "is_compliant: false" matches one of the patterns, so
anything new still fails (EVD-4).
"""
import json
import re
import sys

exceptions = {}
for arg in sys.argv[1:]:
    for test, exc in json.loads(arg).items():
        merged = exceptions.setdefault(test, {"reasons": [], "allowed": []})
        merged["reasons"].append(exc["reason"])
        merged["allowed"] += exc["allowed"]
report, _ = json.JSONDecoder().raw_decode(sys.stdin.read())
results = [r for c in report["Controls"] for t in (c.get("tests") or []) for r in t["results"]]
failed = [r for r in results if r["status"] == "FAIL"]
excepted, unexplained = [], []
for r in failed:
    exc = exceptions.get(r["test_number"])
    bad = [line for line in (r.get("actual_value") or "").splitlines() if "is_compliant: false" in line]
    if exc and bad and all(any(re.search(a, line) for a in exc["allowed"]) for line in bad):
        excepted.append({"test": r["test_number"], "reason": " ".join(exc["reasons"])})
    else:
        unexplained.append(r["test_number"])
totals = report["Totals"]
print(json.dumps({
    "pass": totals["total_pass"], "fail": totals["total_fail"],
    "warn": totals["total_warn"], "info": totals["total_info"],
    "failed": [r["test_number"] for r in failed],
    "excepted": excepted, "unexplained": unexplained,
}))
