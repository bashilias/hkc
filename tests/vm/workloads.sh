#!/bin/bash
# Runs on the node: the workload and token rules hold. Every
# request is a server-side dry run, so nothing is left behind.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
failed=0
trap 'k delete namespace hkc-wl --ignore-not-found --wait=false >/dev/null' EXIT
k delete namespace hkc-wl --ignore-not-found --wait=true >/dev/null
k create namespace hkc-wl >/dev/null

# pod NAMESPACE [OMIT]: a compliant pod; OMIT drops one property.
pod() {
  local tok="automountServiceAccountToken: false" ro="readOnlyRootFilesystem: true," group="runAsGroup: 65534," res="resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}"
  case ${2:-} in token) tok="automountServiceAccountToken: true" ;; ro) ro="" ;; group) group="" ;; limits) res="resources: {requests: {cpu: 10m}}" ;; esac
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: {name: hkc-wl-test, namespace: $1}
spec:
  $tok
  securityContext: {runAsNonRoot: true, runAsUser: 65534, $group seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: $image
      args: [pause]
      securityContext: {$ro allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      $res
YAML
}
expect() { # expect allowed|refused NAME NAMESPACE [OMIT]
  local out got
  if out=$(pod "$3" "${4:-}" | k apply --dry-run=server -f - 2>&1); then got=allowed
  elif grep -q 'HKC:' <<<"$out"; then got=refused
  else got="refused for another reason: $out"; fi
  if [ "$got" = "$1" ]; then echo "PASS $2"; else echo "FAIL $2: expected $1, got $got"; failed=1; fi
}

expect allowed compliant-pod-allowed hkc-wl
expect refused writable-root-refused hkc-wl ro
expect refused root-group-refused hkc-wl group
expect refused missing-limits-refused hkc-wl limits
expect refused pod-in-default-refused default
expect refused default-token-refused hkc-wl token

# IAM-6 for a namespace created after the role ran: its default account was
# changed by the mutating policy when the namespace controller created it.
sa=""
for _ in $(seq 30); do
  sa=$(k -n hkc-wl get serviceaccount default -o jsonpath='{.automountServiceAccountToken}' 2>/dev/null || true)
  [ -n "$sa" ] && break; sleep 2
done
if [ "$sa" = false ]; then echo "PASS new-namespace-default-sa-no-token"
else echo "FAIL new-namespace-default-sa-no-token: got '$sa'"; failed=1; fi

# WL-1: a namespace cannot lift pod security with a label.
if out=$(printf '%s\n' 'apiVersion: v1' 'kind: Namespace' \
    'metadata: {name: hkc-priv-label, labels: {pod-security.kubernetes.io/enforce: privileged}}' |
    k apply --dry-run=server -f - 2>&1); then
  echo "FAIL pod-security-label-refused"; failed=1
elif grep -q 'WL-1' <<<"$out"; then echo "PASS pod-security-label-refused"
else echo "FAIL pod-security-label-refused: refused for another reason: $out"; failed=1; fi

# WL-1: RKE2's stock config exempts tigera-operator; HKC's does not.
k create namespace tigera-operator >/dev/null
out=$(k -n tigera-operator run hkc-priv --image="$image" --dry-run=server \
  --overrides='{"spec":{"containers":[{"name":"hkc-priv","image":"'"$image"'","securityContext":{"privileged":true}}]}}' 2>&1 || true)
k delete namespace tigera-operator --wait=false >/dev/null
if grep -q 'violates PodSecurity' <<<"$out"; then echo "PASS no-stray-pod-security-exemptions"
else echo "FAIL no-stray-pod-security-exemptions: $out"; failed=1; fi
k label namespace hkc-wl hkc-workload-exception=true >/dev/null
expect allowed exception-label-allows hkc-wl ro

# With the annotation the API server needs, so only HKC's policy can refuse it.
token_secret() {
  printf '%s\n' 'apiVersion: v1' 'kind: Secret' 'type: kubernetes.io/service-account-token' \
    'metadata: {name: hkc-token, namespace: hkc-wl, annotations: {kubernetes.io/service-account.name: default}}'
}
if out=$(token_secret | k apply --dry-run=server -f - 2>&1); then
  echo "FAIL long-lived-token-refused"; failed=1
elif grep -q 'IAM-7' <<<"$out"; then echo "PASS long-lived-token-refused"
else echo "FAIL long-lived-token-refused: refused for another reason: $out"; failed=1; fi
exit "$failed"
