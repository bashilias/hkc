#!/bin/bash
# Runs on the node (NET-8): the network rules hold.
#   1. With no policy of its own, a pod reaches nothing, not even a pod in its
#      own namespace (NET-2).
#   2. An ordinary NetworkPolicy opens traffic within a namespace; DNS works.
#   3. Traffic to another namespace stays blocked.
#   4. The metadata rule exists and Cilium accepted it (NET-4). The test VM has
#      no metadata service, so the address cannot be reached either way.
#   5. NodePort services are refused unless the namespace allows them (NET-7).
#   6. A pod in kube-system reaches the API server but not the internet and
#      CoreDNS still resolves names outside the cluster (NET-3).
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
failed=0
cleanup() {
  k delete namespace hkc-net-a hkc-net-b --ignore-not-found --wait=false >/dev/null
  k -n kube-system delete pod hkc-egress-test --ignore-not-found --wait=false >/dev/null
}
trap cleanup EXIT

pod() { # pod NAMESPACE NAME ARGS...
  local ns=$1 name=$2; shift 2
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $name, namespace: $ns, labels: {app: $name}}
spec:
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: $image
      args: [$(IFS=,; echo "$*")]
      securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {cpu: 100m, memory: 64Mi}}
---
YAML
}
svc() { echo "apiVersion: v1
kind: Service
metadata: {name: $2, namespace: $1}
spec: {selector: {app: $2}, ports: [{port: 8080}]}
---"; }

cleanup; k wait --for=delete namespace/hkc-net-a namespace/hkc-net-b --timeout=120s >/dev/null 2>&1 || true
k create namespace hkc-net-a >/dev/null; k create namespace hkc-net-b >/dev/null
{ pod hkc-net-a server netexec,--http-port=8080; svc hkc-net-a server
  pod hkc-net-b server netexec,--http-port=8080; svc hkc-net-b server
  pod hkc-net-a client pause; } | k apply -f - >/dev/null
k -n hkc-net-a wait --for=condition=Ready pod --all --timeout=300s >/dev/null
k -n hkc-net-b wait --for=condition=Ready pod --all --timeout=300s >/dev/null

connect() { k -n hkc-net-a exec client -- /agnhost connect --timeout=5s "$1" >/dev/null 2>&1; }
b_ip=$(k -n hkc-net-b get pod server -o jsonpath='{.status.podIP}')
a_ip=$(k -n hkc-net-a get pod server -o jsonpath='{.status.podIP}')
expect() { # expect pass|blocked NAME TARGET
  if connect "$3"; then got=pass; else got=blocked; fi
  if [ "$got" = "$1" ]; then echo "PASS $2"; else echo "FAIL $2: expected $1, got $got"; failed=1; fi
}

expect blocked default-deny-same-namespace "$a_ip:8080"
expect blocked default-deny-other-namespace "$b_ip:8080"

k apply -f - >/dev/null <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-within-namespace, namespace: hkc-net-a}
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
  ingress: [{from: [{podSelector: {}}]}]
  egress: [{to: [{podSelector: {}}]}]
YAML
sleep 5
expect pass policy-opens-namespace-by-name server.hkc-net-a.svc.cluster.local:8080
expect blocked other-namespace-stays-blocked "$b_ip:8080"

valid=$(k get ciliumclusterwidenetworkpolicy hkc-deny-metadata \
  -o jsonpath='{.status.conditions[?(@.type=="Valid")].status}' 2>&1 || true)
if [ "$valid" = True ]; then echo "PASS metadata-rule-accepted"
else echo "FAIL metadata-rule-accepted: $valid"; failed=1; fi
# NET-7: a NodePort service is refused, unless the namespace has the label.
if k -n hkc-net-a create service nodeport hkc-test --tcp=8080 --dry-run=server >/dev/null 2>&1; then
  echo "FAIL nodeport-refused"; failed=1; else echo "PASS nodeport-refused"; fi
k label namespace hkc-net-a hkc-allow-service-exposure=true >/dev/null
if k -n hkc-net-a create service nodeport hkc-test --tcp=8080 --dry-run=server >/dev/null 2>&1; then
  echo "PASS nodeport-allowed-with-label"; else echo "FAIL nodeport-allowed-with-label"; failed=1; fi

# NET-3: kube-system egress. The node itself reaches the internet, so a block
# from the pod is the policy and not the test VM's network.
pod kube-system hkc-egress-test pause | k apply -f - >/dev/null
k -n kube-system wait --for=condition=Ready pod/hkc-egress-test --timeout=300s >/dev/null
sys_connect() { k -n kube-system exec hkc-egress-test -- /agnhost connect --timeout=5s "$1" 2>&1; }
if curl -sS -o /dev/null --max-time 15 https://rpm.rancher.io; then
  if out=$(sys_connect kubernetes.default.svc.cluster.local:443); then echo "PASS system-pod-reaches-api"
  else echo "FAIL system-pod-reaches-api: $out"; failed=1; fi
  # A failed lookup would also fail the connection; the message tells the two apart.
  if out=$(sys_connect rpm.rancher.io:443); then
    echo "FAIL system-pod-no-internet: connected"; failed=1
  elif grep -qi 'no such host\|lookup' <<<"$out"; then
    echo "FAIL coredns-resolves-external-names: $out"; failed=1
  else echo "PASS system-pod-no-internet"; echo "PASS coredns-resolves-external-names"; fi
else
  echo "FAIL system-pod-no-internet: the node itself cannot reach rpm.rancher.io, so the test proves nothing"; failed=1
fi
exit "$failed"
