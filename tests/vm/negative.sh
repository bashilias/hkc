#!/bin/bash
# Prove that the role and the checks refuse a broken node.
# Switches SELinux to permissive, expects both to fail, then switches it back.
set -euo pipefail
cd "$(dirname "$0")/../.."

cache=$PWD/.cache/vm
port=${HKC_SSH_PORT:-2222}
export ANSIBLE_COLLECTIONS_PATH=$cache/collections ANSIBLE_DEPRECATION_WARNINGS=false
ssh_opts=(-i "$cache/id_ed25519" -p "$port" -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
# shellcheck disable=SC2029 # arguments are meant to run on the node
node() { ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 sudo "$@"; }
# shellcheck disable=SC2329 # called by the EXIT trap
restore() { node setenforce 1; }
trap restore EXIT

node setenforce 0
failed=0

if ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml > "$cache/negative-role.log" 2>&1; then
  echo "FAIL role-refuses-permissive: the role ran on a node with SELinux permissive"; failed=1
elif grep -q 'SELinux is Permissive; HKC requires Enforcing' "$cache/negative-role.log"; then
  echo "PASS role-refuses-permissive"
else
  echo "FAIL role-refuses-permissive: the role failed for another reason; see negative-role.log"; failed=1
fi

if ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "hkc_audit_report_dir=$cache/negative-audit" \
  > "$cache/negative-audit.log" 2>&1; then
  echo "FAIL audit-catches-permissive: the audit passed with SELinux permissive"; failed=1
elif python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); sys.exit(0 if any(c["name"]=="selinux-enforcing" and c["result"]=="fail" for c in r["checks"]) else 1)' \
  "$cache/negative-audit/node1.json"; then
  echo "PASS audit-catches-permissive"
else
  echo "FAIL audit-catches-permissive: the audit failed for another reason; see negative-audit.log"; failed=1
fi
exit "$failed"
