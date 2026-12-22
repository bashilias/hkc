#!/bin/bash
# Runs on the node (acceptance test): an ordinary application runs
# under all of HKC's policies without an exception. Leaves the application
# running; the VM test then reaches it from outside over HTTPS.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

k create namespace hkc-sample --dry-run=client -o yaml | k apply -f - >/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=app.hkc.test \
  -addext subjectAltName=DNS:app.hkc.test -keyout "$tmp/tls.key" -out "$tmp/tls.crt" 2>/dev/null
k -n hkc-sample create secret tls app-tls --cert="$tmp/tls.crt" --key="$tmp/tls.key" \
  --dry-run=client -o yaml | k apply -f - >/dev/null

k apply -f - >/dev/null <<YAML
apiVersion: apps/v1
kind: Deployment
metadata: {name: app, namespace: hkc-sample}
spec:
  replicas: 1
  selector: {matchLabels: {app: app}}
  template:
    metadata: {labels: {app: app}}
    spec:
      automountServiceAccountToken: false
      securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, fsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
      volumes: [{name: data, persistentVolumeClaim: {claimName: data}}]
      containers:
        - name: app
          image: $image
          args: [netexec, --http-port=8080]
          ports: [{containerPort: 8080}]
          securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
          resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
          volumeMounts: [{name: data, mountPath: /data}]
---
# SEC-8: a volume from the default class, which encrypts it.
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: data, namespace: hkc-sample}
spec: {accessModes: [ReadWriteOnce], resources: {requests: {storage: 1Gi}}}
---
apiVersion: v1
kind: Service
metadata: {name: app, namespace: hkc-sample}
spec: {selector: {app: app}, ports: [{port: 80, targetPort: 8080}]}
---
# Only the ingress controller may connect and only to the application port.
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-from-ingress, namespace: hkc-sample}
spec:
  podSelector: {matchLabels: {app: app}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {app.kubernetes.io/name: rke2-traefik}}
      ports: [{port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: {name: app, namespace: hkc-sample}
spec:
  tls: [{hosts: [app.hkc.test], secretName: app-tls}]
  rules:
    - host: app.hkc.test
      http: {paths: [{path: /, pathType: Prefix, backend: {service: {name: app, port: {number: 80}}}}]}
YAML
k -n hkc-sample rollout status deployment/app --timeout=300s
if [ -n "$(k get ns hkc-sample -o jsonpath='{.metadata.labels.hkc-workload-exception}')" ]; then
  echo "FAIL sample-app-without-exception"; exit 1
fi
echo "PASS sample-app-runs-under-all-policies"

# SEC-8: the application writes to its volume, which is a LUKS device here.
got=$(k -n hkc-sample exec deploy/app -- sh -c 'echo hkc > /data/probe && cat /data/probe')
[ "$got" = hkc ] || { echo "FAIL sample-app-writes-volume: $got"; exit 1; }
echo "PASS sample-app-writes-volume"
# The volume is opened on the node that runs the pod; on another node the VM
# test checks it there (it reads the VOLUME line).
pv=$(k -n hkc-sample get pvc data -o jsonpath='{.spec.volumeName}')
node=$(k -n hkc-sample get pod -l app=app -o jsonpath='{.items[0].spec.nodeName}')
if [ "$node" != "$(uname -n)" ]; then echo "VOLUME $node $pv"; exit 0; fi
if grep -q 'type: *LUKS2' <<<"$(cryptsetup status "$pv" 2>&1)"; then echo "PASS volume-encrypted-on-node"
else echo "FAIL volume-encrypted-on-node: $(ls /dev/mapper)"; exit 1; fi
