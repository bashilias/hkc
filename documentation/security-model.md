# Security model

This page explains what HKC protects against, what it accepts on purpose and
where it stops. The individual controls are in the
[control catalogue](compliance/controls.md); what stays with you is in
[Your job as the operator](operator-responsibilities.md).

## Who HKC defends against

| Attacker | Starts with | Must not be able to | How HKC stops them |
|---|---|---|---|
| **Network attacker** | Network access to the nodes or the cluster's endpoints | Reach the API or a workload without signing in; read or change traffic between pods or nodes | A host firewall on every node: SSH and the API only from your administration networks, 80 and 443 for the ingress, everything else dropped. No anonymous API access. TLS 1.2 or newer. SSH with keys only, no root. Pod traffic between nodes encrypted with WireGuard |
| **Compromised workload** | Code running in one container | Escape to the node; reach other namespaces; read other workloads' secrets; use the node's or the cloud's credentials | Pod security `restricted`, SELinux enforcing, the runtime's seccomp profile, read-only root file systems, no service account token by default, a network default deny, the cloud metadata service blocked, `kube-system` unable to reach the internet. Tetragon records shells, token reads and privilege changes |
| **Namespace user** | Legitimate access to one namespace (a developer, a tenant, a CI job) | Become cluster admin; run privileged pods; affect other namespaces | Cannot run privileged pods, weaken pod security, open NodePorts, create never-expiring tokens or run images from unapproved registries. The API audit log records what they change |
| **Supply chain** | A malicious or vulnerable image, chart or dependency | Run unnoticed; run from an unapproved source | Everything HKC downloads is pinned and verified. A registry allowlist, optional signature checks per namespace and Trivy reports on running images |
| **Thief** | A stolen disk, node or backup | Read secrets or workload data from it | Secrets encrypted in etcd with `secretbox`. Every Longhorn volume and its backups encrypted with LUKS2 |

## What HKC does not defend against

- A malicious cluster administrator.
- A compromised hypervisor, cloud provider or hardware.
- Flaws in your application's own code.
- Denial of service by an attacker with large resources.

## Published exceptions

Where HKC accepts less than a standard asks, it says so and gives the reason.
The audit names each one, so nothing is hidden behind a green result.

| Exception | Standard | Why it is accepted |
|---|---|---|
| RKE2's certificate authorities last 10 years | `CP-7` asks for at most three | Replacing a CA on every cluster every few years is disruptive. CA keys are root's only and `rke2 certificate rotate-ca` replaces a compromised CA. Leaf certificates last a year and the audit checks every lifetime |
| A few kube-bench failures for roles and pods of RKE2, Longhorn and the supply-chain tools | CIS 5.1.3, 5.1.6 and others | Listed one by one, with reasons, in [The audit](the-audit.md#kube-bench-exceptions). Each covers a failure only when every offending object matches |
| Longhorn runs privileged in `longhorn-system`; Fluent Bit and Tetragon run outside SELinux's container type | Pod security `restricted`, SELinux confinement | They need host access to do their job. The namespaces stay under the network default deny. See [The audit](the-audit.md#containers-selinux-does-not-confine) |
| SSH stays on the nodes | The generic Kubernetes STIG forbids it | Ansible needs it. Keys only, no root, only from your administration networks |
| No FIPS-validated cryptography | The US DISA STIG for RKE2 | Only that STIG asks for it and RKE2's FIPS builds don't cover Cilium |
| With Rancher on: Rancher's own images by tag, baseline pod security for three namespaces, a `cluster-admin` binding | `SC-3`, `WL-1`, `IAM-4` | See [Rancher](rancher.md#known-risks) |

## Honest limits

Things to know before you rely on HKC:

- **It is beta.** Several parts have never run on a real cluster; the
  [testing guide](testing-guide.md#what-has-never-run-on-a-vm) lists them.
- **The audit reads, it does not attack.** It checks the node, the running
  processes and the cluster's objects. That network policies and admission
  rules really refuse things is proven by the VM test, by trying; on your
  cluster that proof is the test's, not the audit's.
- **The exception labels are as safe as your RBAC.** Whoever may update a
  namespace may lift the workload rules or open NodePorts for it.
- **The break-glass credential cannot be revoked.** `/etc/rancher/rke2/rke2.yaml`
  on the servers is a client certificate. Protect the servers' root accounts
  accordingly.
- **`secretbox` is labelled experimental by RKE2.** HKC picked it because
  RKE2's default is rated weak by Kubernetes and the VM test rotates the key
  on every run to catch a regression.
- **Leap Micro is not in SUSE's RKE2 support matrix; SLE Micro is.** HKC's
  pipeline tests Leap Micro itself, every night, on a single node.
- **kube-bench trails Kubernetes.** Its newest RKE2 benchmark was written for
  older Kubernetes versions. A clean kube-bench result shows what kube-bench
  can check, not formal CIS compliance for the newest release.
- **Node disks are not encrypted by HKC.** Kubernetes objects other than
  Secrets are plain on the node's disk and in etcd snapshots. See
  [Tips](tips.md).
- **Outgoing traffic from the nodes themselves is open.** They need package
  repositories, registries and time servers.
- **The compliance mappings are working mappings**, not legal advice and not
  a certification. See [Compliance](compliance/README.md).

## Reporting a vulnerability

Report security problems in HKC privately, as described in
[SECURITY.md](../SECURITY.md). Please don't open a public issue for them.
