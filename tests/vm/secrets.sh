#!/bin/bash
# Runs on the node: Secrets are encrypted in etcd with secretbox and a
# key rotation keeps them readable and re-encrypts them.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
tls=/var/lib/rancher/rke2/server/tls/etcd
etcd_pod=$(k -n kube-system get pods -l component=etcd -o name | head -n 1)
# The Secret as etcd stores it, NUL bytes dropped so bash can hold it.
raw() {
  k -n kube-system exec "$etcd_pod" -- etcdctl --cacert "$tls/server-ca.crt" \
    --cert "$tls/server-client.crt" --key "$tls/server-client.key" \
    get /registry/secrets/default/hkc-secret-test --print-value-only | tr -d '\0'
}
status() { /usr/bin/rke2 secrets-encrypt status 2>&1 || true; }

value="hkc-test-$RANDOM$RANDOM"
k -n default delete secret hkc-secret-test --ignore-not-found >/dev/null
k -n default create secret generic hkc-secret-test --from-literal=v="$value" >/dev/null
trap 'k -n default delete secret hkc-secret-test --ignore-not-found >/dev/null' EXIT

stored=$(raw)
before=${stored:0:60}
echo "stored before rotation: $(tr -c '[:print:]' '.' <<<"$before")"
[[ $before == k8s:enc:secretbox:v1:* ]] || { echo "FAIL not encrypted with secretbox"; exit 1; }
[[ $stored != *"$value"* ]] || { echo "FAIL plain text in etcd"; exit 1; }

/usr/bin/rke2 secrets-encrypt rotate-keys
for _ in $(seq 60); do
  grep -q reencrypt_finished <<<"$(status)" && break
  sleep 5
done
status
grep -q reencrypt_finished <<<"$(status)" || { echo "FAIL rotation did not finish"; exit 1; }

stored=$(raw)
after=${stored:0:60}
echo "stored after rotation: $(tr -c '[:print:]' '.' <<<"$after")"
[[ $after == k8s:enc:secretbox:v1:* ]] || { echo "FAIL not encrypted after rotation"; exit 1; }
# The key name follows the prefix; a rotation must change it.
[ "$(cut -d: -f5 <<<"$before")" != "$(cut -d: -f5 <<<"$after")" ] || { echo "FAIL key name unchanged"; exit 1; }
read_back=$(k -n default get secret hkc-secret-test -o jsonpath='{.data.v}' | base64 -d)
[ "$read_back" = "$value" ] || { echo "FAIL value changed after rotation"; exit 1; }
echo "PASS secrets-encryption-and-rotation"
