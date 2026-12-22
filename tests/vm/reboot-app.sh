#!/bin/bash
# Runs on the first server: a stateless application with two
# replicas on different nodes and a PodDisruptionBudget, reachable through the
# ingress, so the VM test can prove that a reboot by kured causes no downtime.
# On a single node it gets one replica and no budget: nothing could survive a
# reboot there and a budget would stop the drain.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
nodes=$(k get nodes -o name | wc -l)
replicas=$([ "$nodes" -gt 1 ] && echo 2 || echo 1)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
k create namespace hkc-reboot --dry-run=client -o yaml | k apply -f - >/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=reboot.hkc.test \
  -addext subjectAltName=DNS:reboot.hkc.test -keyout "$tmp/tls.key" -out "$tmp/tls.crt" 2>/dev/null
k -n hkc-reboot create secret tls tls --cert="$tmp/tls.crt" --key="$tmp/tls.key" \
  --dry-run=client -o yaml | k apply -f - >/dev/null
k apply -f - >/dev/null <<YAML
apiVersion: apps/v1
kind: Deployment
metadata: {name: web, namespace: hkc-reboot}
spec:
  replicas: $replicas
  selector: {matchLabels: {app: web}}
  template:
    metadata: {labels: {app: web}}
    spec:
      automountServiceAccountToken: false
      securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
      affinity:
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            - {labelSelector: {matchLabels: {app: web}}, topologyKey: kubernetes.io/hostname}
      containers:
        - name: web
          image: $image
          args: [netexec, --http-port=8080]
          ports: [{containerPort: 8080}]
          readinessProbe: {httpGet: {path: /healthz, port: 8080}, periodSeconds: 2}
          securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
          resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: web, namespace: hkc-reboot}
spec: {selector: {app: web}, ports: [{port: 80, targetPort: 8080}]}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-from-ingress, namespace: hkc-reboot}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {app.kubernetes.io/name: rke2-traefik}}
      ports: [{port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: {name: web, namespace: hkc-reboot}
spec:
  tls: [{hosts: [reboot.hkc.test], secretName: tls}]
  rules:
    - host: reboot.hkc.test
      http: {paths: [{path: /, pathType: Prefix, backend: {service: {name: web, port: {number: 80}}}}]}
YAML
if [ "$replicas" = 2 ]; then
  k apply -f - >/dev/null <<'YAML'
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: {name: web, namespace: hkc-reboot}
spec: {minAvailable: 1, selector: {matchLabels: {app: web}}}
YAML
fi
k -n hkc-reboot rollout status deployment/web --timeout=300s >/dev/null
echo "PASS reboot-app-running ($replicas replica(s))"
