#!/bin/bash
# SC-4: the vendored signing key must match the fingerprint in the role.
set -euo pipefail
cd "$(dirname "$0")/.."
want=$(sed -n 's/^hkc_rke2_rpm_key_fingerprint: //p' roles/hkc/defaults/main.yml)
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
got=$(gpg --homedir "$home" --quiet --with-colons --show-keys roles/hkc/files/rancher-rpm.asc \
  | grep '^fpr:' | head -n 1 | cut -d: -f10)
if [ "$got" != "$want" ]; then
  echo "rancher-rpm.asc fingerprint $got, expected $want" >&2
  exit 1
fi
echo "signing key ok: $got"
