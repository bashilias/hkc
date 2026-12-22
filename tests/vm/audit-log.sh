#!/bin/bash
# Runs on the node (LOG-1): every kind of change HKC's audit policy
# records in full shows up in the API server's audit log at that level, sign-ins
# and token use show up and the content of Secrets, ConfigMaps and tokens
# never does.
set -euo pipefail
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
log=/var/lib/rancher/rke2/server/logs/audit.log
image=registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
m=$(openssl rand -hex 4)
ns=hkc-audit-$m
secret_value=hkc-secret-$(openssl rand -hex 12)
cm_value=hkc-configmap-$(openssl rand -hex 12)
start=$(stat -c %s "$log")
cleanup() {
  k delete namespace "$ns" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  k delete validatingadmissionpolicybinding "hkc-audit-probe-$m" --ignore-not-found >/dev/null 2>&1 || true
  k delete validatingadmissionpolicy "hkc-audit-probe-$m" --ignore-not-found >/dev/null 2>&1 || true
  k -n kube-system delete helmchartconfig "hkc-audit-probe-$m" --ignore-not-found >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Namespace and its pod security labels.
k create namespace "$ns" >/dev/null
k label namespace "$ns" pod-security.kubernetes.io/warn=restricted >/dev/null
# Content that must never reach the log.
k -n "$ns" create secret generic probe --from-literal=v="$secret_value" >/dev/null
k -n "$ns" create configmap probe --from-literal=v="$cm_value" >/dev/null
# Access rights.
k -n "$ns" create serviceaccount probe >/dev/null
k -n "$ns" create role probe --verb=get --resource=pods >/dev/null
k -n "$ns" create rolebinding probe --role=probe --serviceaccount="$ns:probe" >/dev/null
# A pod, created and deleted.
k -n "$ns" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata: {name: probe}
spec:
  serviceAccountName: probe
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: $image
      args: [pause]
      securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
YAML
k -n "$ns" delete pod probe --wait=false >/dev/null
# An admission policy and its binding; it allows everything.
k apply -f - >/dev/null <<YAML
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata: {name: hkc-audit-probe-$m}
spec:
  failurePolicy: Ignore
  matchConstraints:
    resourceRules: [{apiGroups: [""], apiVersions: [v1], operations: [CREATE], resources: [configmaps]}]
  validations: [{expression: "true"}]
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata: {name: hkc-audit-probe-$m}
spec:
  policyName: hkc-audit-probe-$m
  validationActions: [Audit]
  matchResources:
    namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: $ns}}
YAML
# Logging settings: chart settings, as for the log sender. No chart of this
# name exists, so it changes nothing.
k apply -f - >/dev/null <<YAML
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata: {name: hkc-audit-probe-$m, namespace: kube-system}
spec:
  valuesContent: "probe: true"
YAML
# Tokens and sign-in.
token=$(k -n "$ns" create token probe --duration=10m)
k auth whoami >/dev/null
k create -f - >/dev/null <<YAML
apiVersion: authentication.k8s.io/v1
kind: TokenReview
spec: {token: "$token"}
YAML
curl -sk -o /dev/null --max-time 10 https://127.0.0.1:6443/version || true
# An ordinary read.
k -n "$ns" get pods >/dev/null

python3 -I - "$log" "$start" "$ns" "$m" "$secret_value" "$cm_value" "$token" <<'PY'
import base64, json, sys, time
log, start, ns, m, secret_value, cm_value, token = sys.argv[1:]
start = int(start)
def ref(e, resource, name=None, namespace=None, sub=None):
    o = e.get("objectRef") or {}
    return (o.get("resource") == resource and (name is None or o.get("name") == name)
            and (namespace is None or o.get("namespace") == namespace) and o.get("subresource") == sub)
def full(level):
    return lambda e: e["level"] == level and "requestObject" in e
def meta(e):
    return e["level"] == "Metadata" and "requestObject" not in e and "responseObject" not in e
expect = {
    "namespace-created-in-full": (lambda e: e["verb"] == "create" and ref(e, "namespaces", ns), full("RequestResponse")),
    "namespace-labels-in-full": (lambda e: e["verb"] == "patch" and ref(e, "namespaces", ns),
        lambda e: e["level"] == "RequestResponse" and "pod-security.kubernetes.io/warn" in json.dumps(e.get("requestObject"))),
    "secret-metadata-only": (lambda e: e["verb"] == "create" and ref(e, "secrets", "probe", ns), meta),
    "configmap-metadata-only": (lambda e: e["verb"] == "create" and ref(e, "configmaps", "probe", ns), meta),
    "serviceaccount-in-full": (lambda e: e["verb"] == "create" and ref(e, "serviceaccounts", "probe", ns), full("Request")),
    "role-in-full": (lambda e: e["verb"] == "create" and ref(e, "roles", "probe", ns), full("RequestResponse")),
    "rolebinding-in-full": (lambda e: e["verb"] == "create" and ref(e, "rolebindings", "probe", ns), full("RequestResponse")),
    "pod-created-in-full": (lambda e: e["verb"] == "create" and ref(e, "pods", "probe", ns), full("RequestResponse")),
    "pod-deleted-in-full": (lambda e: e["verb"] == "delete" and ref(e, "pods", "probe", ns),
        lambda e: e["level"] == "RequestResponse" and "responseObject" in e),
    "admission-policy-in-full": (lambda e: e["verb"] == "create" and ref(e, "validatingadmissionpolicies", f"hkc-audit-probe-{m}"),
        full("RequestResponse")),
    "admission-binding-in-full": (lambda e: e["verb"] == "create" and ref(e, "validatingadmissionpolicybindings", f"hkc-audit-probe-{m}"),
        full("RequestResponse")),
    "chart-settings-in-full": (lambda e: e["verb"] == "create" and ref(e, "helmchartconfigs", f"hkc-audit-probe-{m}", "kube-system"),
        full("Request")),
    "token-request-metadata-only": (lambda e: e["verb"] == "create" and ref(e, "serviceaccounts", "probe", ns, "token"), meta),
    "token-review-metadata-only": (lambda e: e["verb"] == "create" and ref(e, "tokenreviews"), meta),
    "sign-in-whoami-in-full": (lambda e: e["verb"] == "create" and ref(e, "selfsubjectreviews"),
        lambda e: e["level"] == "RequestResponse" and bool(((e.get("responseObject") or {}).get("status") or {}).get("userInfo"))),
    "failed-sign-in-recorded": (lambda e: e.get("requestURI") == "/version" and (e.get("responseStatus") or {}).get("code") == 401,
        lambda e: e["level"] == "Metadata"),
    "read-metadata-only": (lambda e: e["verb"] == "list" and ref(e, "pods", None, ns), meta),
}
found = {}
for _ in range(30):
    with open(log, "rb") as f:
        f.seek(start)
        raw = f.read()
    for line in raw.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        for name, (match, _) in expect.items():
            if name not in found and match(e):
                found[name] = e
    if len(found) == len(expect):
        break
    time.sleep(2)
failed = 0
for name, (_, good) in expect.items():
    e = found.get(name)
    if e is not None and good(e):
        print(f"PASS audit-{name}")
    else:
        failed = 1
        print(f"FAIL audit-{name}: " + (json.dumps(e)[:1500] if e else "no event found"))
text = raw.decode(errors="replace")
for name, value in (("secret", secret_value), ("configmap", cm_value), ("token", token)):
    b64 = base64.b64encode(value.encode()).decode()
    if value in text or b64 in text:
        failed = 1
        print(f"FAIL audit-{name}-content-not-logged")
    else:
        print(f"PASS audit-{name}-content-not-logged")
sys.exit(failed)
PY
