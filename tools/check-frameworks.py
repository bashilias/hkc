"""EVD-3: check the framework mapping (roles/hkc/vars/frameworks.yml).

- Its controls are exactly the controls of documentation/compliance/controls.md.
- Every control a check in hkc-checks.sh.j2 names is in it.
- Every reference has the form of its framework, so a typo is caught.
- The CIS numbers are for the benchmark kube-bench runs.
Run by tools/lint.sh.
"""
import re
import sys

import yaml

fw = yaml.safe_load(open("roles/hkc/vars/frameworks.yml"))["hkc_frameworks"]
defaults = yaml.safe_load(open("roles/hkc/defaults/main.yml"))
catalogue = re.findall(r"^\| `([A-Z]+-\d+)`", open("documentation/compliance/controls.md").read(), re.M)
template = open("roles/hkc/templates/hkc-checks.sh.j2").read()
used = {c for m in re.findall(r"^check \S+ (\S+) ", template, re.M) for c in m.split(",")}

forms = {
    "nis2": r"\d{1,2}(\.\d{1,2})?",
    "cis": r"\d\.\d{1,2}(\.\d{1,2})?",
    "bsi": r"(APP\.4\.4|SYS\.1\.6)\.A\d{1,2}",
    # ISO/IEC 27001:2022 Annex A: A.5.1 to A.5.37, A.6.1 to A.6.8,
    # A.7.1 to A.7.14, A.8.1 to A.8.34.
    "iso27001": r"A\.(5\.([1-9]|[12]\d|3[0-7])|6\.[1-8]|7\.([1-9]|1[0-4])|8\.([1-9]|[12]\d|3[0-4]))",
}
errors = []
controls = fw["controls"]
# A control may appear in more than one table of controls.md (the Rancher
# subsection repeats IDs it touches): compare the set of IDs.
if set(controls) != set(catalogue):
    errors.append("controls differ from documentation/compliance/controls.md: missing %s, unknown %s"
                  % (sorted(set(catalogue) - set(controls)), sorted(set(controls) - set(catalogue))))
if used - set(controls):
    errors.append("checks name controls without a mapping: %s" % sorted(used - set(controls)))
if set(fw["frameworks"]) != set(forms):
    errors.append("frameworks are %s, want %s" % (sorted(fw["frameworks"]), sorted(forms)))
for control, refs in controls.items():
    for name, values in (refs or {}).items():
        if name not in forms:
            errors.append(f"{control}: unknown framework {name}")
            continue
        for v in values:
            if not isinstance(v, str) or not re.fullmatch(forms[name], v):
                errors.append(f"{control}: {name} reference {v!r} has the wrong form")
        if len(set(values)) != len(values):
            errors.append(f"{control}: {name} lists a reference twice")
if fw["frameworks"]["cis"]["benchmark"] != defaults["hkc_kube_bench_benchmark"]:
    errors.append("CIS numbers are for %s, kube-bench runs %s: review the cis references"
                  % (fw["frameworks"]["cis"]["benchmark"], defaults["hkc_kube_bench_benchmark"]))
for e in errors:
    print("frameworks.yml: " + e)
sys.exit(1 if errors else 0)
