#!/bin/bash
# The Leap Micro test image: download once, verify every time.
#   tests/vm/image.sh --name   print the newest image's file name (needs curl only)
#   tests/vm/image.sh          download what is missing and verify it (needs gpg)
# Test harness only; see documentation/development.md.
set -euo pipefail
cd "$(dirname "$0")/../.."

cache=$PWD/.cache/vm
base=https://download.opensuse.org/distribution/leap-micro/6.2/appliances
# openSUSE Project Signing Key; the same file is vendored next to this script.
key_fpr=AD485664E901B867051AB15F35A2F86E29B700A4
log() { echo "[vm-test] $*" >&2; }

name=$(curl -sSfL --max-time 60 --retry 3 "$base/" \
  | grep -oE 'openSUSE-Leap-Micro\.x86_64-6\.2-Base-qcow-Build[0-9.]+\.qcow2' | sort -uV | tail -n 1)
[ -n "$name" ] || { log "no Leap Micro image found at $base"; exit 1; }
if [ "${1:-}" = --name ]; then echo "$name"; exit 0; fi

mkdir -p "$cache"
for f in "$name.sha256" "$name.sha256.asc" "$name"; do
  [ -s "$cache/$f" ] && continue
  log "downloading $f"
  # A stalled mirror fails within a minute and the download starts again,
  # often from another mirror, instead of hanging until the job's timeout.
  curl -sSfL --retry 2 --retry-all-errors --max-time 1200 \
    --speed-limit 500000 --speed-time 60 -o "$cache/$f.part" "$base/$f"
  mv "$cache/$f.part" "$cache/$f"
done

gpghome=$(mktemp -d)
gpg --homedir "$gpghome" --quiet --import tests/vm/opensuse-project-signing-key.asc
status=$(gpg --homedir "$gpghome" --status-fd 1 --verify "$cache/$name.sha256.asc" "$cache/$name.sha256" 2>/dev/null || true)
rm -rf "$gpghome"
if ! grep -q "^\[GNUPG:\] VALIDSIG $key_fpr " <<<"$status"; then
  log "checksum file is not signed by $key_fpr"; exit 1
fi
(cd "$cache" && sha256sum --quiet -c "$name.sha256")
log "image verified: $name"
echo "$name"
