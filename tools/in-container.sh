#!/bin/bash
# Runs a command inside the tools container, with the repo mounted.
set -euo pipefail
cd "$(dirname "$0")/.."
podman build --quiet --tag localhost/hkc-tools --file tests/Containerfile tests >/dev/null
exec podman run --rm --security-opt label=disable \
  --device /dev/kvm --network host --env HKC_KEEP_VM --env HKC_SSH_PORT --env HKC_SERVERS --env HKC_AGENTS --env HKC_VM_MEMORY \
  --volume "$PWD:/src" --workdir /src localhost/hkc-tools "$@"
