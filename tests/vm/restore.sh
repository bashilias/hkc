#!/bin/bash
# Runs on the first server (DR-4): restore the cluster from an etcd
# snapshot, in three steps so the VM test can stop and rejoin the other
# servers in between, as RKE2's procedure for several servers asks:
#   save    save a snapshot, then make a change that the restore must undo
#   reset   reset etcd to the snapshot and start this server again
#   finish  once every node is back: restart Longhorn's manager, check
# On one server the test runs all three in a row. See
# documentation/backup-and-restore.md, "Restoring the cluster from a snapshot".
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
snapdir=/var/lib/rancher/rke2/server/db/snapshots
state=/root/hkc-restore-snapshot

case ${1:?save, reset or finish} in
save)
  k -n default create configmap hkc-dr-before --from-literal=at=before >/dev/null
  rke2 etcd-snapshot save --name hkc-dr >/dev/null 2>&1
  snap=$(find "$snapdir" -maxdepth 1 -name 'hkc-dr-*' -printf '%T@ %p\n' | sort -n | tail -n 1 | cut -d' ' -f2)
  [ -n "$snap" ] || { echo "FAIL snapshot-saved"; exit 1; }
  echo "$snap" > "$state"
  echo "PASS snapshot-saved ($(basename "$snap"))"
  k -n default create configmap hkc-dr-after --from-literal=at=after >/dev/null
  ;;
reset)
  snap=$(cat "$state")
  systemctl stop rke2-server
  rke2 server --cluster-reset --cluster-reset-restore-path="$snap" >/tmp/hkc-cluster-reset.log 2>&1 \
    || { echo "FAIL cluster-reset"; tail -n 20 /tmp/hkc-cluster-reset.log; exit 1; }
  systemctl start rke2-server
  for _ in $(seq 60); do k wait --for=condition=Ready "node/$(uname -n)" --timeout=10s >/dev/null 2>&1 && break; sleep 10; done
  ;;
finish)
  for _ in $(seq 60); do k wait --for=condition=Ready node --all --timeout=10s >/dev/null 2>&1 && break; sleep 10; done
  # Longhorn's engine monitor stops syncing while the API server is away.
  if k -n longhorn-system get daemonset longhorn-manager >/dev/null 2>&1; then
    k -n longhorn-system rollout restart daemonset/longhorn-manager >/dev/null
    k -n longhorn-system rollout status daemonset/longhorn-manager --timeout=600s >/dev/null
  fi
  if k -n default get configmap hkc-dr-before >/dev/null 2>&1 && ! k -n default get configmap hkc-dr-after >/dev/null 2>&1; then
    echo "PASS cluster-restored-to-snapshot"
  else
    echo "FAIL cluster-restored-to-snapshot: $(k -n default get configmap -o name 2>&1 | paste -sd' ')"; exit 1
  fi
  k -n default delete configmap hkc-dr-before >/dev/null
  rm -f "$(cat "$state")" "$state"
  ;;
esac
