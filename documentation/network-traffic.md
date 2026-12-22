# Network traffic

On an HKC cluster, a new pod can resolve DNS names and do nothing else. It
cannot reach other pods, not even in its own namespace and nothing can reach
it. You open exactly the traffic an application needs with ordinary
Kubernetes NetworkPolicies.

This page explains the starting point, gives the policies you will need most,
and lists the rules HKC puts in place. All rules are Cilium objects in RKE2's
manifests folder, which RKE2 applies and keeps applied.

## Why default deny

If one pod is compromised, the attacker gets that pod's network access. With
default deny, that is only what you explicitly allowed. Without it, it is the
whole cluster.

HKC applies the default deny as one cluster-wide Cilium policy,
`hkc-default-deny`. It covers every namespace except `kube-system`, including
namespaces created later, so nobody has to remember to add a policy to a new
namespace. DNS to the cluster's DNS service stays open, because nearly every
workload needs it and it is not a path to other pods.

## How allowing works

Cilium allows a connection when any policy allows it. Policies add up; you
never edit HKC's policy. For a connection to work, both sides must allow it:

- the **receiving** pod needs an `Ingress` rule that admits the sender;
- the **sending** pod needs an `Egress` rule that lets it out.

If client and server are in different namespaces, that means a policy in each.

## Common policies

### Traffic within one namespace

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-within-namespace, namespace: team-a}
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
  ingress: [{from: [{podSelector: {}}]}]
  egress: [{to: [{podSelector: {}}]}]
```

The VM test uses this policy to prove that it opens the namespace and nothing
more: the pods can talk to each other, DNS still works and another namespace
stays unreachable.

### From the internet, through the ingress controller

Traffic from outside arrives at Traefik in `kube-system`, which forwards it to
your pod. Allow Traefik in on the application's port:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-from-ingress, namespace: team-a}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {app.kubernetes.io/name: rke2-traefik}}
      ports: [{port: 8080}]
```

### From one namespace to another

The frontend in `team-a` calls the API in `team-b` on port 8080.

```yaml
# In team-b: let team-a's frontend in.
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-from-team-a, namespace: team-b}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: team-a}}
          podSelector: {matchLabels: {app: frontend}}
      ports: [{port: 8080}]
---
# In team-a: let the frontend out to team-b's API.
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-to-team-b, namespace: team-a}
spec:
  podSelector: {matchLabels: {app: frontend}}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: team-b}}
          podSelector: {matchLabels: {app: api}}
      ports: [{port: 8080}]
```

### Out to an external service

Allow only the addresses and ports the application needs:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-to-payment-api, namespace: team-a}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 203.0.113.0/24}}]
      ports: [{port: 443}]
```

Cilium can also allow by DNS name with its own `CiliumNetworkPolicy`
(`toFQDNs`). HKC uses that itself for the registries; see
[Supply chain](supply-chain.md#host-names-for-registries).

### To the Kubernetes API

Pods that talk to the API server, such as operators, need an egress rule to
it. Cilium treats the API server as a special identity, so the reliable way
is a `CiliumNetworkPolicy` with `toEntities: [kube-apiserver]`. HKC's own
Longhorn policy does it this way. Such a pod also needs its own service
account; the default one mounts no token.

## HKC's rules for pods

| Rule | What it does | Why | Control |
|---|---|---|---|
| `hkc-default-deny` | Pods outside `hkc_system_namespaces` (only `kube-system`) get no traffic in or out, except DNS to the cluster's DNS service | A compromised pod reaches nothing it was not allowed to | `NET-2` |
| `hkc-system-egress` | Pods in `kube-system` connect only to Cilium's `cluster` and `kube-apiserver` entities (other pods, the nodes, the API server) | See "System namespaces" below | `NET-3` |
| `hkc-dns-upstream` | CoreDNS may also connect to `world` on port 53 | CoreDNS forwards names outside the cluster to the nodes' DNS servers. Only port 53, so CoreDNS is no path to anything else | `NET-3` |
| `hkc-deny-metadata` | No pod reaches `hkc_net_metadata_cidrs` | See below | `NET-4` |

The audit checks that Cilium accepted all four (`network-rules-in-force`).
Components HKC installs add their own narrow rules (Longhorn, Fluent Bit,
policy-controller, Trivy, Rancher); each is described on its page.

### What no policy can open: cloud metadata

`hkc-deny-metadata` blocks every pod from 169.254.169.254 (AWS, Azure, Google
Cloud, OpenStack, Hetzner and most others), AWS's IPv6 address `fd00:ec2::254`
and Alibaba's 100.100.100.200. These services hand out the machine's cloud
credentials. The rule is a deny rule and in Cilium a deny always wins, so no
namespace policy can open it. On its own it blocks nothing else. Tetragon also
records which pod tried ([Runtime detection](runtime-detection.md)).

### System namespaces

RKE2's CIS profile gives `kube-system` one network policy per component for
incoming traffic: only pods in `kube-system` may connect to each other, with
exceptions for DNS, Traefik's ports 80 and 443, the metrics server and the
admission webhooks. HKC adds nothing to these.

RKE2's policies limit only incoming traffic. HKC limits outgoing traffic:
pods in `kube-system` connect only inside the cluster.

| Component | Connects to | Allowed by |
|---|---|---|
| CoreDNS | The API server; upstream DNS servers on port 53 | `hkc-system-egress`, `hkc-dns-upstream` |
| CoreDNS autoscaler, snapshot controller | The API server | `hkc-system-egress` |
| Metrics server | The API server; every kubelet on port 10250 | `hkc-system-egress` (nodes are in `cluster`) |
| Traefik | Backends in every namespace; the API server | `hkc-system-egress` |
| Helm install jobs | The API server; charts come inline or bundled, nothing is downloaded | `hkc-system-egress` |
| Cilium, the control plane, kube-proxy | | Host networking: not pods to Cilium; the host firewall covers them |

What this rules out, on purpose:

- **Traefik cannot reach backends outside the cluster** (an `ExternalName`
  service) **or fetch certificates from an ACME server** such as Let's
  Encrypt. If you want either, add a `CiliumNetworkPolicy` in `kube-system`
  for Traefik with the exact destination; Cilium allows what any policy
  allows.
- **DNS tunnelling through the upstream DNS servers is not prevented.** That
  needs DNS filtering at those servers.

### Webhooks and other nodes

Longhorn, policy-controller and Rancher run admission webhooks, which the API
server calls. Their network rules accept Cilium's `kube-apiserver` entity
**and** `remote-node`. In a cluster with several servers, an API server on
another node reaches the webhook's pod from that node's tunnel address, which
Cilium labels `remote-node`, not `kube-apiserver`; without it, webhook calls
fail depending on which server answers the request.

The trade-off, accepted by the maintainer: those webhook ports are open to
any process in the nodes' host network, not only the API server. Outside the
platform namespaces pods cannot use the host network (pod security forbids
it), so what remains is the nodes' own processes and platform pods.

## Encryption between nodes

Pod traffic between nodes is encrypted with WireGuard by Cilium (`NET-5`).
Traffic between control-plane components on the host already uses TLS, so
Cilium's node-to-node encryption is not turned on as well. WireGuard uses UDP
51871 between nodes. The audit checks it (`pod-traffic-encrypted`).

## The node's own firewall

Separate from pod policies, Cilium's host firewall (`hkc-host-firewall`)
decides what reaches the nodes from outside the cluster. HKC uses it instead
of firewalld: Leap Micro ships firewalld disabled and RKE2's known issues say
it should stay off on RKE2 nodes.

| Port | From | Why |
|---|---|---|
| Everything | Inside the cluster (pods, other nodes, the API server, health checks) | Kubernetes, etcd and Cilium talk between nodes on many ports |
| 9345, 6443, 10250, 2379, 2380, 4240 (TCP); 8472, 51871 (UDP) | `hkc_node_cidrs` | A joining node is not yet known to Cilium, so it needs these to reach the cluster: RKE2's join port, the API, the kubelet, etcd, Cilium's health checks, VXLAN and WireGuard |
| 22 (SSH), 6443 (Kubernetes API) | `hkc_admin_cidrs` | Ansible and kubectl. The kubelet, etcd and RKE2's join port are not reachable from outside |
| 80, 443 (Traefik) | `hkc_ingress_cidrs`, default everyone | Traefik serves applications on these host ports; port 80 only redirects to HTTPS. An empty list closes both |
| Everything else | Dropped | Once a node has a host policy, Cilium denies what the policy does not allow |

Outgoing traffic from the nodes themselves is not limited: they need package
repositories, registries and time servers.

`hkc_host_firewall_audit: true` makes Cilium log what it would drop instead of
dropping it, for rolling the firewall out on an existing cluster. It applies
to every Cilium policy, so set it back to `false` once the rules are
confirmed.

## The ingress: Traefik

Traefik as RKE2 ships it, running as a DaemonSet on host ports 80 and 443.
HKC changes three things through a `HelmChartConfig`:

| Setting | Why | Control |
|---|---|---|
| HTTP redirects permanently to HTTPS | Nothing is served unencrypted | `NET-6` |
| TLS 1.2 at least | No TLS 1.0 or 1.1 at the edge | `NET-6`, `CP-5` |
| The dashboard off | RKE2 turns it on. It is not published, but a management page nobody needs is one less thing to protect | `NET-9` |

Certificates for your applications are yours: a TLS Secret per Ingress, or a
tool such as cert-manager. Until you provide one, Traefik answers HTTPS with
its own self-signed certificate.

NodePort and LoadBalancer services are refused outside namespaces labelled
`hkc-allow-service-exposure=true` (`NET-7`): traffic from outside comes in
through Traefik, with TLS. See [Deploying workloads](deploying-workloads.md).
