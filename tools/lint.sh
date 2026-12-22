#!/bin/bash
# Runs every check that needs no VM. Same as the pipeline's lint job.
set -euo pipefail
cd "$(dirname "$0")/.."
yamllint --strict .
shellcheck tools/*.sh tests/vm/*.sh
# The audit's check script is a template: render it with the role's defaults,
# for a server and an agent, without and with OIDC and Rancher and check the
# shell.
for role in server agent; do for oidc in "" "https://issuer.example"; do
  python3 -I - "$oidc" "$role" <<'PY' | shellcheck -s bash -
import shlex, sys, jinja2, yaml
values = yaml.safe_load(open("roles/hkc/defaults/main.yml"))
values["hkc_oidc_issuer_url"] = sys.argv[1]
values["hkc_rke2_node_role"] = sys.argv[2]
values["hkc_rancher_enabled"] = bool(sys.argv[1])
values["hkc_rancher_hostname"] = "rancher.example.org"
env = jinja2.Environment()
env.filters["quote"] = shlex.quote  # as Ansible's quote filter
print(env.from_string(open("roles/hkc/templates/hkc-checks.sh.j2").read()).render(**values))
PY
done; done
zizmor --offline --min-severity low .github/workflows
tools/check-keys.sh
# EVD-3: the framework mapping matches the controls and the checks.
python3 -I tools/check-frameworks.py
ansible-lint
