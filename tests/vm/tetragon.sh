#!/bin/bash
# Runs on the node (LOG-5, LOG-6): Tetragon records each of HKC's
# starting rules. A test pod that passes HKC's admission rules does each thing
# once; the script then finds every event in Tetragon's export file.
#   1. A shell started in the container: Tetragon's own exec events.
#   2. A read of the pod's service account token.
#   3. A read of /etc/shadow. The pod gets the image's shadow group (42), so
#      the read succeeds.
#   4. A connection to 169.254.169.254. The test VM serves no metadata and
#      NET-4 drops the packets; the attempt is what is logged.
#   5. setuid(0) (socat's setuid-early option) and adding a capability
#      (setpriv --inh-caps). The kernel refuses both; the attempt is logged.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
ns=hkc-tetragon
failed=0
trap 'k delete namespace "$ns" --ignore-not-found --wait=false >/dev/null' EXIT
k delete namespace "$ns" --ignore-not-found --wait=true >/dev/null
k create namespace "$ns" >/dev/null

# Its own service account: the default one may not mount a token (IAM-6).
k apply -f - >/dev/null <<YAML
apiVersion: v1
kind: ServiceAccount
metadata: {name: probe, namespace: $ns}
---
apiVersion: v1
kind: Pod
metadata: {name: probe, namespace: $ns}
spec:
  serviceAccountName: probe
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, supplementalGroups: [42], seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: $image
      args: [pause]
      securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
YAML
k -n "$ns" wait --for=condition=Ready pod/probe --timeout=300s >/dev/null

# This node's agent must have loaded every rule before the test starts.
node=$(uname -n | tr '[:upper:]' '[:lower:]')
agent=$(k -n kube-system get pods -l app.kubernetes.io/name=tetragon --field-selector "spec.nodeName=$node" \
  -o jsonpath='{.items[0].metadata.name}')
rules_enabled() {
  k -n kube-system exec "$agent" -c tetragon -- tetra tracingpolicy list -o json 2>&1 | python3 -I -c '
import json, sys
lines = [l for l in sys.stdin.read().splitlines() if l.startswith("{")]
pols = {p.get("name"): p.get("state", "") for p in json.loads(lines[-1]).get("policies", [])} if lines else {}
want = ["hkc-sensitive-files", "hkc-metadata-access", "hkc-privilege-change"]
print(" ".join(n + "=" + pols.get(n, "missing") for n in want))
sys.exit(any(pols.get(n) != "TP_STATE_ENABLED" for n in want))'
}
states=""
for _ in $(seq 24); do states=$(rules_enabled) && break; sleep 5; done
echo "rules on $node: $states"

marker=hkc-shell-$RANDOM$RANDOM
x() { k -n "$ns" exec probe -- "$@" >/dev/null 2>&1; }
x /bin/bash -c "true $marker" || true
x cat /var/run/secrets/kubernetes.io/serviceaccount/token || { echo "FAIL tetragon-token-read: the pod has no token"; failed=1; }
x cat /etc/shadow || { echo "FAIL tetragon-shadow-read: the pod cannot read /etc/shadow"; failed=1; }
x /agnhost connect --timeout=3s 169.254.169.254:80 || true
x socat -u OPEN:/dev/null,setuid-early=0 STDOUT || true
x setpriv --inh-caps=+net_raw true || true

# Wait up to two minutes for every event; print one line per rule.
python3 -I - "$ns" "$marker" <<'PY' || failed=1
import glob, json, sys, time
ns, marker = sys.argv[1], sys.argv[2]

def kprobe(policy, test):
    def match(e):
        p = e.get("process_kprobe")
        return bool(p) and p.get("policy_name") == policy and test(p)
    return match

def arg(p, i, kind):
    a = p.get("args", [])
    return a[i].get(kind, {}) if len(a) > i else {}

def shell(e):
    p = e.get("process_exec", {}).get("process", {})
    return p.get("binary") == "/bin/bash" and marker in p.get("arguments", "")

def shell_with_creds(e):
    return shell(e) and e["process_exec"]["process"].get("process_credentials", {}).get("uid") == 65534

expected = {
    "tetragon-shell-in-container": shell,
    "tetragon-exec-shows-user": shell_with_creds,
    "tetragon-token-read": kprobe("hkc-sensitive-files",
        lambda p: "kubernetes.io/serviceaccount/" in arg(p, 0, "file_arg").get("path", "")),
    "tetragon-shadow-read": kprobe("hkc-sensitive-files",
        lambda p: arg(p, 0, "file_arg").get("path") == "/etc/shadow"),
    "tetragon-metadata-connect": kprobe("hkc-metadata-access",
        lambda p: arg(p, 0, "sock_arg").get("daddr") == "169.254.169.254"),
    "tetragon-setuid-root": kprobe("hkc-privilege-change",
        lambda p: "setuid" in p.get("function_name", "")),
    "tetragon-capability-change": kprobe("hkc-privilege-change",
        lambda p: p.get("function_name") == "security_capset"),
}
found = {}
for _ in range(24):
    for path in sorted(glob.glob("/var/log/tetragon/*.log")):
        for line in open(path, errors="replace"):
            try:
                e = json.loads(line)
            except ValueError:
                continue
            body = next(iter(v for k, v in e.items() if k.startswith("process_")), {})
            if body.get("process", {}).get("pod", {}).get("namespace") != ns:
                continue
            for name, match in expected.items():
                if name not in found and match(e):
                    found[name] = line.strip()
    if len(found) == len(expected):
        break
    time.sleep(5)
for name in expected:
    if name in found:
        print(f"PASS {name}")
    else:
        print(f"FAIL {name}: no matching event in /var/log/tetragon")
if len(found) < len(expected):
    print("Events seen for the test pod:")
    for path in sorted(glob.glob("/var/log/tetragon/*.log")):
        for line in open(path, errors="replace"):
            if f'"namespace":"{ns}"' in line:
                print("    " + line.strip()[:600])
sys.exit(len(found) < len(expected))
PY
if [ "$failed" != 0 ]; then
  echo "Export folder and the agent's log on $node:"
  stat -c "    %n %s bytes %y %C" /var/log/tetragon /var/log/tetragon/* || true
  k -n kube-system logs "$agent" -c tetragon --tail=40 | sed 's/^/    /' || true
fi
k delete namespace "$ns" --wait=true >/dev/null
exit "$failed"
