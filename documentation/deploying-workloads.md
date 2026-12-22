# Deploying workloads

HKC's rules are strict, but an ordinary, well-behaved application runs under
them without any exception. The VM test proves that on every run with a
sample application. This page explains the rules, shows that application,
and explains how to grant an exception when you really need one.

## The rules every pod meets

Outside `kube-system` and the platform namespaces, every pod must meet these
rules.

**Pod security `restricted`**, enforced by Kubernetes itself:

- runs as a non-root user (`runAsNonRoot: true`);
- no privilege escalation (`allowPrivilegeEscalation: false`);
- all capabilities dropped (`capabilities.drop: [ALL]`);
- a seccomp profile (`RuntimeDefault`);
- no privileged mode, host namespaces or host paths.

**HKC's admission policies**, on top:

| Rule | Why | Exception label lifts it? |
|---|---|---|
| Every container has `readOnlyRootFilesystem: true` | A compromised program cannot change itself. Mount an `emptyDir` where it must write | Yes |
| A group other than 0 (`runAsGroup`, on the pod or each container) | Group 0 can read files owned by root's group | Yes |
| CPU and memory requests and a memory limit, on every container | One pod cannot starve the node. No CPU limit is required: it throttles bursts without protecting anyone | Yes |
| Images only from approved registries | See [Supply chain](supply-chain.md). This one also applies in platform namespaces | No |
| No pods in `default` or `kube-public` | Workloads belong in their own namespace, where policies apply | No |
| A pod on the `default` service account may not mount its token | Every pod in a namespace shares that account. Give a pod that needs the API its own service account | No |
| No Secrets of type `kubernetes.io/service-account-token` | Such a token never expires. Pods get short-lived tokens automatically; for outside tools use `kubectl create token`. With Rancher on, Fleet's namespaces are let through ([why](rancher.md#known-risks)) | No |
| No NodePort or LoadBalancer services, no external IPs | Traffic from outside comes in through the ingress controller, with TLS | Separate label, see below |
| A namespace's pod security label may only be `restricted` | Otherwise anyone who can label a namespace could turn pod security off for it | No |

When something is refused, the error message starts with `HKC:`, says what is
missing and names the control (for example `WL-3`).

Also on every namespace: the network default deny. A new pod can resolve DNS
and nothing else until a NetworkPolicy allows more; see
[Network traffic](network-traffic.md).

## Before your first deployment: allow your registry

Out of the box, only the registries of HKC's own components are approved.
Add the registries your applications come from, each ending in `/`:

```yaml
hkc_image_registries_extra:
  - registry.example.com/team-a/
  - registry.k8s.io/e2e-test-images/   # the sample app below
```

Then run the playbook again. Why images are refused and how to tell which
rule refused one: [Why was my image rejected?](how-to/why-was-my-image-rejected.md).

## A complete example

This is the application the VM test deploys (from `tests/vm/sample-app.sh`,
with the host name changed). It has a deployment, an encrypted volume, a
service, a network policy and an HTTPS ingress, with no exception.

```yaml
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
      securityContext:
        runAsNonRoot: true
        runAsUser: 65534
        runAsGroup: 65534
        fsGroup: 65534
        seccompProfile: {type: RuntimeDefault}
      volumes: [{name: data, persistentVolumeClaim: {claimName: data}}]
      containers:
        - name: app
          image: registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
          args: [netexec, --http-port=8080]
          ports: [{containerPort: 8080}]
          securityContext:
            readOnlyRootFilesystem: true
            allowPrivilegeEscalation: false
            capabilities: {drop: [ALL]}
          resources:
            requests: {cpu: 10m, memory: 16Mi}
            limits: {memory: 64Mi}
          volumeMounts: [{name: data, mountPath: /data}]
---
# No storageClassName: the default, hkc-encrypted, encrypts the volume.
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
  tls: [{hosts: [app.example.com], secretName: app-tls}]
  rules:
    - host: app.example.com
      http: {paths: [{path: /, pathType: Prefix, backend: {service: {name: app, port: {number: 80}}}}]}
```

Create the namespace first (`kubectl create namespace hkc-sample`) and the TLS
Secret `app-tls` with your certificate. Pin images by digest, as above: the
digest decides what runs, whatever happens to the tag.

## Granting an exception

Some software cannot meet every rule: an image that writes to its own file
system, or a vendor chart without resource requests. HKC gives you one
visible switch per namespace instead of quietly weakening the rules for
everyone.

### Workload rules: `hkc-workload-exception=true`

```sh
kubectl label namespace legacy-app hkc-workload-exception=true
```

This lifts the three workload rules (read-only root file system, non-zero
group, requests and limits) for every pod in that namespace. It does **not**
lift pod security `restricted`, the registry allowlist, the token rules or the
network default deny.

Prefer fixing the workload: an `emptyDir` for the paths it writes to, a
`runAsGroup`, resource values. Use the label when that is not possible and
put the reason in an annotation so the next person knows why. The audit lists
every labelled namespace as `operator` (`workload-exceptions`) and you can
list them yourself:

```sh
kubectl get namespaces -l hkc-workload-exception=true
```

### Exposing a service directly: `hkc-allow-service-exposure=true`

```sh
kubectl label namespace edge-proxy hkc-allow-service-exposure=true
```

This allows NodePort and LoadBalancer services and external IPs in that
namespace. Most applications don't need it: use an Ingress. The host firewall
opens only SSH, the API and ports 80 and 443 from outside and HKC does not
test NodePort traffic through it, so test yours before relying on it.

### Privileged workloads: platform namespaces

Some infrastructure software, such as storage or monitoring agents, must run
privileged. Pod security `restricted` cannot be lifted with a label in an
ordinary namespace. Only namespaces in `hkc_platform_namespaces` may set the
`pod-security.kubernetes.io/enforce` label to something weaker and they are
exempt from HKC's workload and token rules (not from the registry allowlist
or the network default deny).

`hkc_platform_namespaces` is a role variable, so adding one is a change to
your inventory, reviewed like any other. Its default is computed from what is
on (`longhorn-system`, `hkc-logging` while logs are sent, Rancher's namespaces
while Rancher is on). Setting it replaces that list, so copy the expression
from `roles/hkc/defaults/main.yml` and add to it. Then label the namespace
with the pod security level it needs.

### Who may grant exceptions

Anyone who may label namespaces can add the two labels above. Treat the right
to update namespaces as an administrator's right in your RBAC and review who
has it.

## Giving people access

With OIDC configured, users and groups from your identity provider appear
with the prefix `oidc:`. Bind them with ordinary RBAC, preferably per
namespace:

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: {name: team-a-edit, namespace: team-a}
subjects:
  - kind: Group
    name: "oidc:team-a"
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: edit
  apiGroup: rbac.authorization.k8s.io
```

Keep cluster-wide admin rights to a short, documented list of people. How
users get a kubeconfig that signs in through OIDC depends on your identity
provider and client tooling; HKC configures the API server side only. See
[Signing in with Entra ID](how-to/sign-in-with-entra-id.md).
