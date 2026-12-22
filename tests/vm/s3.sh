#!/bin/bash
# A local S3 server for the backup test. Test harness only.
#   tests/vm/s3.sh DIR PORT ACCESS SECRET
# Downloads rclone once (pinned version and SHA-256, checked on every run),
# makes a self-signed
# certificate for 10.0.2.2 (the host as the VM sees it), creates the bucket
# hkc-backups and serves DIR/data over HTTPS until killed.
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=$1 port=$2 access=$3 secret=$4
version=v1.76.1
sha256=76e009a1d5d9325eeec3f9e0f6140c48f7b06a8cc66cec4d8ce8f1024ffa6c31
zip=.cache/vm/rclone-$version-linux-amd64.zip
mkdir -p "$dir/data/hkc-backups"
[ -s "$zip" ] || curl -sSfL --max-time 300 -o "$zip" \
  "https://github.com/rclone/rclone/releases/download/$version/rclone-$version-linux-amd64.zip"
echo "$sha256  $zip" | sha256sum --quiet -c
python3 -I -c 'import sys, zipfile; open(sys.argv[2], "wb").write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[3]))' \
  "$zip" "$dir/rclone" "rclone-$version-linux-amd64/rclone"
chmod 0755 "$dir/rclone"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=hkc-test-s3 \
  -addext subjectAltName=IP:10.0.2.2 -addext basicConstraints=critical,CA:TRUE \
  -keyout "$dir/tls.key" -out "$dir/tls.crt" 2>/dev/null
exec env RCLONE_CONFIG=/dev/null "$dir/rclone" serve s3 --addr "0.0.0.0:$port" \
  --cert "$dir/tls.crt" --key "$dir/tls.key" --auth-key "$access,$secret" "$dir/data"
