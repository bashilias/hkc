#!/bin/bash
# Runs on the node: the registry allowlist (SC-1), signature
# checks in a labelled namespace (SC-2) and vulnerability reports (SC-5).
# Admission tests are server-side dry runs, except one pod whose image is
# then changed; both test namespaces are deleted at the end.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
agnhost=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
# Signed in GitHub Actions by sigstore/policy-controller's release workflow
# (keyless); the inventory's test policy names that identity.
signed=ghcr.io/sigstore/policy-controller/policy-controller@sha256:0bcd60beb93f4427c29cf3a669743caf58490e98ded4380c33c09f092734a6ab
failed=0
# shellcheck disable=SC2329 # called by the EXIT trap
cleanup() { k delete namespace hkc-sc hkc-sigs --ignore-not-found --wait=false >/dev/null; }
trap cleanup EXIT
k delete namespace hkc-sc hkc-sigs --ignore-not-found --wait=true >/dev/null
k create namespace hkc-sc >/dev/null
k create namespace hkc-sigs >/dev/null
k label namespace hkc-sigs policy.sigstore.dev/include=true >/dev/null

# pod NAMESPACE IMAGE [INIT_IMAGE]: a pod that meets every other rule.
pod() {
  local init=""
  [ -n "${3:-}" ] && init="initContainers: [{name: i, image: \"$3\", args: [pause], securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}, resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}}]"
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: {name: hkc-sc-test, namespace: $1}
spec:
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  $init
  containers:
    - name: c
      image: "$2"
      args: [pause]
      securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
YAML
}
# verdict allowed|refused NAME PATTERN OUTPUT RC: refused counts only if the
# refusal matches PATTERN, so a refusal for another reason is a failure.
verdict() {
  local got
  if [ "$5" = 0 ]; then got=allowed
  elif grep -qE "$3" <<<"$4"; then got=refused
  else got="refused for another reason: $4"; fi
  if [ "$got" = "$1" ]; then echo "PASS $2"; else echo "FAIL $2: expected $1, got $got"; failed=1; fi
}
expect() { # expect allowed|refused NAME PATTERN NAMESPACE IMAGE [INIT_IMAGE]
  local out rc=0
  out=$(pod "$4" "$5" "${6:-}" | k apply --dry-run=server -f - 2>&1) || rc=$?
  verdict "$1" "$2" "$3" "$out" "$rc"
}

# --- SC-1: the registry allowlist ------------------------------------------
expect allowed listed-registry-allowed 'HKC:' hkc-sc "$agnhost"
expect refused unlisted-registry-refused 'HKC: .*SC-1' hkc-sc quay.io/hkc-test/unlisted:1.0
# No registry means Docker Hub's library, which is not listed.
expect refused short-name-refused 'HKC: .*docker.io/library/busybox' hkc-sc busybox:1.37
# A prefix only counts up to its slash.
expect refused prefix-lookalike-refused 'HKC: .*SC-1' hkc-sc docker.io/longhornio-test/longhorn-manager:v1
expect refused unlisted-init-container-refused 'HKC: .*SC-1' hkc-sc "$agnhost" quay.io/hkc-test/unlisted:1.0
# A pod created with a listed image cannot switch to another one later, not
# even through an ephemeral (debug) container.
pod hkc-sc "$agnhost" | sed 's/name: hkc-sc-test/name: hkc-sc-real/' | k apply -f - >/dev/null
rc=0; out=$(k -n hkc-sc set image pod/hkc-sc-real c=quay.io/hkc-test/unlisted:1.0 --dry-run=server 2>&1) || rc=$?
verdict refused image-change-refused 'HKC: .*SC-1' "$out" "$rc"
rc=0
out=$(k -n hkc-sc get pod hkc-sc-real -o json | python3 -I -c '
import json, sys
p = json.load(sys.stdin)
p["spec"]["ephemeralContainers"] = [{"name": "debug", "image": "quay.io/hkc-test/unlisted:1.0",
    "targetContainerName": "c", "securityContext": {"allowPrivilegeEscalation": False,
    "capabilities": {"drop": ["ALL"]}}}]
print(json.dumps(p))' | k replace --raw '/api/v1/namespaces/hkc-sc/pods/hkc-sc-real/ephemeralcontainers?dryRun=All' -f - 2>&1) || rc=$?
verdict refused ephemeral-container-refused 'HKC: .*SC-1' "$out" "$rc"

# --- SC-2: signatures in a labelled namespace -------------------------------
# policy-controller picks up the inventory's policy in the background.
rc=1
for _ in $(seq 36); do
  rc=0; out=$(pod hkc-sigs "$signed" | k apply --dry-run=server -f - 2>&1) || rc=$?
  [ "$rc" = 0 ] && break; sleep 5
done
verdict allowed signed-image-allowed 'policy.sigstore.dev' "$out" "$rc"
# agnhost has no signature from that identity.
expect refused unsigned-image-refused 'no matching signatures|no signatures found' hkc-sigs "$agnhost"
# Outside labelled namespaces signatures are not checked.
expect allowed unlabelled-namespace-unchecked 'policy.sigstore.dev' hkc-sc "$agnhost"

# --- SC-5: a vulnerability report for the sample application ----------------
reports=""
for _ in $(seq 90); do
  reports=$(k -n hkc-sample get vulnerabilityreports.aquasecurity.github.io --no-headers 2>/dev/null || true)
  [ -n "$reports" ] && break; sleep 10
done
if [ -n "$reports" ]; then echo "PASS sample-app-scanned"; while IFS= read -r line; do echo "    $line"; done <<<"$reports"
else
  echo "FAIL sample-app-scanned: no report in 15 minutes"
  k -n trivy-system get pods,jobs 2>&1 | sed 's/^/    /'
  k -n trivy-system logs deployment/trivy-operator --tail=30 2>&1 | sed 's/^/    /'
  failed=1
fi
exit "$failed"
