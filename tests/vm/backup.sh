#!/bin/bash
# Runs on the node (DR-3): back up the sample application's volume to
# the S3 target and restore it into a new volume. Uses the Kubernetes
# snapshot API: a VolumeSnapshot of class hkc-test-backup is a Longhorn backup.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062

avail=""
for _ in $(seq 30); do
  avail=$(k -n longhorn-system get backuptargets.longhorn.io default -o jsonpath='{.status.available}' 2>/dev/null || true)
  [ "$avail" = true ] && break; sleep 10
done
[ "$avail" = true ] || { echo "FAIL backup-target-available: $(k -n longhorn-system get backuptargets.longhorn.io default -o jsonpath='{.status.conditions}' 2>&1)"; exit 1; }
echo "PASS backup-target-available"

k apply -f - >/dev/null <<YAML
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshotClass
metadata: {name: hkc-test-backup}
driver: driver.longhorn.io
deletionPolicy: Delete
parameters: {type: bak}
---
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata: {name: data-backup, namespace: hkc-sample}
spec: {volumeSnapshotClassName: hkc-test-backup, source: {persistentVolumeClaimName: data}}
YAML
ready=""
for _ in $(seq 60); do
  ready=$(k -n hkc-sample get volumesnapshot data-backup -o jsonpath='{.status.readyToUse}' 2>/dev/null || true)
  [ "$ready" = true ] && break; sleep 10
done
[ "$ready" = true ] || { echo "FAIL volume-backed-up: $(k -n hkc-sample get volumesnapshot data-backup -o jsonpath='{.status}' 2>&1)"; exit 1; }
echo "PASS volume-backed-up"

k apply -f - >/dev/null <<YAML
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: data-restored, namespace: hkc-sample}
spec:
  accessModes: [ReadWriteOnce]
  resources: {requests: {storage: 1Gi}}
  dataSource: {name: data-backup, kind: VolumeSnapshot, apiGroup: snapshot.storage.k8s.io}
---
apiVersion: v1
kind: Pod
metadata: {name: restored, namespace: hkc-sample}
spec:
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, fsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  volumes: [{name: data, persistentVolumeClaim: {claimName: data-restored}}]
  containers:
    - name: c
      image: $image
      args: [pause]
      securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
      volumeMounts: [{name: data, mountPath: /data}]
YAML
k -n hkc-sample wait --for=condition=Ready pod/restored --timeout=600s >/dev/null \
  || { echo "FAIL volume-restored-from-backup: $(k -n hkc-sample describe pod restored | tail -n 8)"; exit 1; }
got=$(k -n hkc-sample exec restored -- cat /data/probe)
[ "$got" = hkc ] || { echo "FAIL volume-restored-from-backup: '$got'"; exit 1; }
echo "PASS volume-restored-from-backup"
k -n hkc-sample delete pod restored --wait=false >/dev/null
