# Control catalogue

Every control HKC works to, with its stable ID, what it asks, how HKC meets
it and what proves it. The IDs (`NODE-2`, `NET-3` and so on) are the ones the
audit report uses. They never change meaning and are never reused.

The framework references for each control live in one data file,
`roles/hkc/vars/frameworks.yml`; the [CIS](cis.md), [NIS2](nis2.md) and
[BSI and ISO 27001](bsi-and-iso.md) pages show them per framework. The lint
(`tools/check-frameworks.py`) checks that this page and that file list exactly
the same controls.

**Status** in the tables:

- **HKC**: the role sets it, nothing needed from you.
- **Shared**: HKC provides the mechanism; you supply something (storage, an
  identity provider, a receiver) or run the process.
- **Yours**: no cluster can deliver it. The audit reports it as `operator`.
- **Partial**: HKC covers part of it; the note says which part is missing.
- **Exception**: HKC deliberately does not meet it; the note says why.

**Proven by** names the audit checks (see [The audit](../the-audit.md)), the
VM test (`tests/vm/`), or kube-bench (the CIS benchmark the audit runs).

## Node and operating system (`NODE`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `NODE-1` | The system partition is read-only; changes go through transactional updates and can be rolled back | HKC | Given by Leap Micro; the role refuses a writable system. `system-read-only` |
| `NODE-2` | SELinux is enforcing and RKE2's SELinux policy is installed and loaded | HKC | `selinux-enforcing`, `rke2-selinux-installed`, `rke2-selinux-loaded`, `selinux-labels-match-policy`, `no-selinux-denials`, `unconfined-only-where-published` |
| `NODE-3` | The kernel settings RKE2's CIS profile expects are set before RKE2 starts | HKC | Copied from RKE2's own file; RKE2 refuses to start without them |
| `NODE-4` | The `etcd` user and group exist on servers | HKC | Created by the role; `etcd-runs-as-etcd` |
| `NODE-5` | The kubelet refuses anonymous requests, authorises every request and has its read-only port off | HKC | RKE2's CIS profile. kube-bench 4.2.x |
| `NODE-6` | Kubelet configuration and kubeconfig files are owned by root and not readable by others | HKC | RKE2's CIS profile; the admin kubeconfig mode `0600`. kube-bench 4.1.x |
| `NODE-7` | The kubelet limits processes per pod and uses only approved TLS cipher suites | HKC | `kubelet-pod-max-pids`, `kubelet-tls-ciphers` |
| `NODE-8` | The kubelet gives every pod the runtime's default seccomp profile | HKC | `kubelet-seccomp-default` |
| `NODE-9` | A host firewall allows only the ports the cluster needs from outside | HKC | Cilium's host firewall ([Network traffic](../network-traffic.md#the-nodes-own-firewall)). The VM test probes from outside: the API answers, the kubelet does not |
| `NODE-10` | SSH accepts keys only, refuses root and is reachable only from the administration networks | HKC | `sshd-no-root-login`, `sshd-no-passwords`, `sshd-no-keyboard-interactive`, `sshd-no-x11`, `sshd-no-sha1-macs`; the host firewall. SSH itself stays: an exception to the generic Kubernetes STIG, because Ansible needs it |
| `NODE-11` | Every node synchronises its clock | HKC | `clock-synchronised` |
| `NODE-12` | Nodes run no packages or services the cluster does not need | Partial | Largely given by Leap Micro's minimal image; SSH forwarding is off (`sshd-no-x11`). No full inventory check |
| `NODE-13` | Node disks are encrypted | Yours | Needs a way to unlock at boot that depends on your hardware. Set up when installing Leap Micro |

## Control plane (`CP`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `CP-1` | RKE2 runs with `profile: cis` | HKC | `node-ready`, `pods-healthy` (the cluster runs with it) |
| `CP-2` | The API server refuses anonymous requests | HKC | `apiserver-refuses-anonymous`; the VM test expects HTTP 401 |
| `CP-3` | The API server authorises with Node and RBAC, never "always allow" | HKC | RKE2's default. kube-bench 1.2.6 to 1.2.8 |
| `CP-4` | The NodeRestriction admission plugin is on; for EventRateLimit, AlwaysPullImages and DenyServiceExternalIPs a decision is recorded | HKC | `apiserver-admission-plugins`, `kubelet-ensure-secret-pulled-images`; the decisions are in [Hardening](../hardening.md#admission-plugins-cis-leaves-to-a-decision) |
| `CP-5` | All traffic between components uses TLS 1.2 or 1.3 with approved cipher suites | HKC | `apiserver-tls-min-version`, `kubelet-tls-min-version`, `kubelet-tls-ciphers` |
| `CP-6` | The API server, etcd and the kubelets cannot be reached from outside, except the API on 6443 from the administration networks | HKC | The host firewall; the VM test probes from outside |
| `CP-7` | Certificates rotate before they expire, none lasts longer than three years and CA keys are root's only | Exception | RKE2's CAs last 10 years (published exception, see [Hardening](../hardening.md#certificates)). `certificates-within-limits`, `ca-keys-root-only` |
| `CP-8` | Controller manager and scheduler have profiling off and listen locally only | HKC | RKE2's CIS profile. kube-bench 1.3, 1.4 |
| `CP-9` | Control-plane configuration files are owned by root with mode 600 | HKC | RKE2's profile; HKC's own files are `0600`. kube-bench 1.1.x |
| `CP-10` | FIPS-validated cryptography | Exception | Not a goal: only the US DISA STIG asks for it and RKE2's FIPS builds don't cover Cilium |

## Datastore and secrets (`SEC`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `SEC-1` | etcd uses TLS between members and with clients and accepts only clients with a certificate | HKC | `etcd-client-cert-auth`, `etcd-peer-client-cert-auth` |
| `SEC-2` | etcd is reachable only from inside the cluster | Partial | The host firewall closes etcd's ports to the outside; nodes in `hkc_node_cidrs`, agents included, can reach them and etcd then demands a client certificate (`SEC-1`) |
| `SEC-3` | Secrets are encrypted at rest | HKC | `secretbox`. The VM test reads etcd and finds only ciphertext |
| `SEC-4` | The encryption key can be rotated and existing Secrets re-encrypted | Shared | `rke2 secrets-encrypt rotate-keys`, rotated by the VM test on every run. When to rotate is yours |
| `SEC-5` | etcd runs as its own unprivileged user and its data folder is closed to others | HKC | `etcd-runs-as-etcd`, `etcd-data-closed` |
| `SEC-6` | Only subjects that need them can read Secrets | Partial | HKC's components are kept away from Secrets they don't need (Longhorn's CSI controller, Trivy Operator). Your RBAC decides the rest |
| `SEC-7` | HKC's components take no secrets from environment variables; workloads that do are reported | Partial | HKC's components use files (for example the log sender's credentials). The audit does not yet report other workloads that use environment variables for secrets |
| `SEC-8` | Persistent volumes are encrypted at rest, with a key also kept outside the cluster | Shared | Longhorn LUKS2 by default; you keep the key. `default-storage-encrypted`; the VM test checks the volume is a LUKS2 device |

## Identity and access (`IAM`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `IAM-1` | People sign in through an identity provider (OIDC), not with certificates, static tokens or passwords | Shared | `hkc_oidc_*`; `oidc-sign-in` (`operator` until set). The VM test signs in with a test issuer. With Rancher: `rancher-sign-in` |
| `IAM-2` | Sign-in uses multi-factor authentication | Yours | Your identity provider. `mfa-at-sign-in` is always `operator` |
| `IAM-3` | RKE2's admin credential is a break-glass account: on the servers only, root only, not for daily work, every use in the audit log | Shared | Kubeconfig mode `0600`; the audit log records every use. Keeping it for emergencies is yours |
| `IAM-4` | Cluster-admin is bound only to a short, documented list | Yours | Your RBAC. With Rancher on, the chart binds Rancher's account to `cluster-admin` (published) |
| `IAM-5` | Roles HKC ships contain no wildcards; roles that do are reported | Partial | HKC's own roles have none; kube-bench 5.1.3 reports wildcard roles, with published exceptions. No separate listing of roles that can bind, escalate or impersonate |
| `IAM-6` | In every namespace the default service account does not mount its token | HKC | A mutating admission policy plus a check rule; `default-sa-no-token` |
| `IAM-7` | Service account tokens are short-lived and bound to their pod; no long-lived token Secrets | HKC | Admission policy `hkc-no-long-lived-tokens`. With Rancher on, Fleet's namespaces are let through ([Rancher](../rancher.md#known-risks)) |
| `IAM-8` | A list of every subject and what it may do, for your access review | Yours | Not built: the audit does not produce this list yet. The review itself is always yours |

## Workloads (`WL`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `WL-1` | Pod security `restricted` is enforced in every namespace by default | HKC | RKE2's profile with HKC's own configuration (only `kube-system` exempt) and a rule against weakening namespace labels. `pod-security-exempts-system-only`; the VM test |
| `WL-2` | Every namespace with a lower level is on a published list with its reason | HKC | `hkc_platform_namespaces`, documented per component. `workload-exceptions`, `rancher-pod-security` |
| `WL-3` | Read-only root file system, non-zero group and no mounted token for pods that don't need the API | HKC | Admission policies; the VM test (`workloads.sh`) |
| `WL-4` | Resource requests and limits | Partial | Every container must declare CPU and memory requests and a memory limit. No namespace defaults (LimitRange) or quotas |
| `WL-5` | No workloads in `default`, `kube-system` or `kube-public` | Partial | Pods are refused in `default` and `kube-public`. `kube-system` is not blocked: RKE2 and HKC put their own components there |
| `WL-6` | A documented, visible way to grant one workload an exception | HKC | The label `hkc-workload-exception=true`; `workload-exceptions` lists it |

## Network (`NET`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `NET-1` | The network plugin enforces network policies | HKC | Cilium. `cilium-ready`, `nm-ignores-cilium` |
| `NET-2` | Every namespace denies all traffic by default, including namespaces created later | HKC | `hkc-default-deny`. `network-rules-in-force`; the VM test (`network.sh`) |
| `NET-3` | System namespaces reach only what they need, not the internet | HKC | `hkc-system-egress`, `hkc-dns-upstream`, the security responder off. `network-rules-in-force`, `no-security-responder`; the VM test |
| `NET-4` | Pods cannot reach a cloud metadata service | HKC | `hkc-deny-metadata`. `network-rules-in-force`; the VM has no metadata service, so the test checks the rule is accepted |
| `NET-5` | Traffic between nodes is encrypted | HKC | Cilium with WireGuard. `pod-traffic-encrypted` |
| `NET-6` | Services are exposed to the outside with TLS only | HKC | Traefik redirects HTTP to HTTPS, TLS 1.2 at least. The VM test; with Rancher `rancher-serves-operator-cert` |
| `NET-7` | No node ports, load balancers or external IPs unless a namespace is allowed to | HKC | Admission policy and `DenyServiceExternalIPs`. `apiserver-admission-plugins`; the VM test |
| `NET-8` | A test proves a pod in one namespace cannot reach a pod in another | HKC | The VM test (`network.sh`) |
| `NET-9` | No dashboard or management page is reachable without signing in | HKC | Traefik's dashboard off, Longhorn's UI not run, Tetragon's metrics off. With Rancher: `rancher-running`, `rancher-requires-sign-in` |

## Supply chain (`SC`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `SC-1` | Images run only from an allowlist of registries | HKC | Admission policy `hkc-image-registries`. `image-registry-allowlist`; the VM test (`supply-chain.sh`) |
| `SC-2` | Image signatures are verified before a pod is admitted | Shared | policy-controller, in namespaces you label, against your policies. `image-signatures` (`operator` until one is labelled) |
| `SC-3` | HKC's own components are referenced by digest | Partial | Every image HKC sets is pinned by digest. Images Rancher installs by itself are by tag (published exception) |
| `SC-4` | Everything the role downloads has a pinned version and a verified checksum or signature | HKC | Checksums in the defaults; signed RPM repository. A wrong checksum stops the run |
| `SC-5` | Running images are scanned for known vulnerabilities and the result is in the report | HKC | Trivy Operator. `vulnerability-scanning`; `vulnerabilities` in the report |
| `SC-6` | Each release lists the components and versions it installs | HKC | [Versions](../versions.md) |
| `SC-7` | HKC publishes how to report a vulnerability in HKC privately | HKC | [SECURITY.md](../../SECURITY.md) |

## Logging and detection (`LOG`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `LOG-1` | The API server writes an audit log under HKC's own policy: Secrets at metadata level; changes to access, pods and pod security in full | HKC | `audit-policy-hkc`; the VM test (`audit-log.sh`). With Rancher: `rancher-audit-log` |
| `LOG-2` | Audit logs rotate and are kept for a set period | HKC | RKE2's rotation (30 days, 10 files of 100 MB); longer retention off the cluster. `audit-log-rotation` |
| `LOG-3` | Audit, node and container logs can be sent off the cluster over TLS | Shared | Fluent Bit to your receiver. `log-sender-running` (`operator` without a destination) |
| `LOG-4` | If the receiver is down, logs are buffered and sent later | HKC | Fluent Bit's disk buffer. The VM test (`logging.sh`) stops the receiver and finds the events afterwards |
| `LOG-5` | Runtime detection watches processes, files and network use on every node | HKC | Tetragon. `tetragon-on-every-node`, `tetragon-writes-export` |
| `LOG-6` | Detections exist for at least: anonymous requests, a pod running as root, a pod created from inside a pod, a change to admission settings | Shared | Tetragon's rules for node events and the audit log for API events; `tetragon-rules-loaded`, the VM test (`tetragon.sh`). The alerts themselves are configured at your receiver |

## Backup and recovery (`DR`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `DR-1` | etcd snapshots are taken on a schedule | HKC | Every 6 hours, 28 kept. `etcd-snapshot-schedule` |
| `DR-2` | Snapshots are copied off the nodes and encrypted there | Shared | `hkc_etcd_s3`; you supply the bucket and its encryption. `etcd-snapshots-off-node` |
| `DR-3` | Persistent volumes are backed up off the cluster | Shared | `hkc_longhorn_backup`. `volume-backups-scheduled`; the VM test backs up and restores a volume |
| `DR-4` | The pipeline restores a cluster from a snapshot and checks that it works | HKC | The VM test (`restore.sh`), followed by the audit |
| `DR-5` | The whole configuration is in the Ansible inventory, so a lost cluster can be rebuilt | Yours | Keep the inventory and vault complete and in version control |
| `DR-6` | The control plane survives the loss of one server | Shared | Three or more servers, an odd number. `servers-survive-one-loss` |

## Updates (`UPD`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `UPD-1` | Each release names the exact versions it was tested with | HKC | [Versions](../versions.md) |
| `UPD-2` | Nodes install OS updates automatically and reboot one at a time | HKC | transactional-update and kured. `updates-reboot-through-kured`, `update-timer-on`, `rebootmgr-off`, `kured-on-every-node`; the VM test (`reboot-app.sh`) |
| `UPD-3` | Upgrading RKE2 is a documented, tested run of the role | Partial | `site.yml` with a new `hkc_rke2_minor` ([Updates and upgrades](../updates-and-upgrades.md)); `rancher-upgrades-with-role`. Not yet run on a VM |
| `UPD-4` | Components and images an upgrade replaces are removed | HKC | The kubelet's image cleanup and snapper's limits. `old-images-removed`, `old-snapshots-removed` |
| `UPD-5` | The report states which benchmark version each scanner ran and against which Kubernetes version | HKC | `versions` and `kube_bench.benchmark`, `kube_bench.version` in the report |

## Evidence (`EVD`)

| ID | Requirement | Status | How and proven by |
|---|---|---|---|
| `EVD-1` | One command audits the cluster and fails if any control is not met | HKC | `bashilias.hkc.audit` |
| `EVD-2` | The report is machine-readable and gives, for every check, the result and what was looked at | HKC | JSON per node, with `evidence` |
| `EVD-3` | Every control is mapped to CIS, BSI, NIS2 and ISO 27001 | Partial | `roles/hkc/vars/frameworks.yml`, in the report per check and per framework. A working mapping, not reviewed by anyone qualified; ISO is indicative; NSA/CISA is not in the report |
| `EVD-4` | Every exception is published with its reason | HKC | These pages and the exceptions in the defaults the audit reads |
| `EVD-5` | The audit runs kube-bench and adds HKC's own checks only where it does not cover a control | HKC | [The audit](../the-audit.md) |
| `EVD-6` | Controls that need the operator are shown as theirs, never as passed | HKC | The `operator` result |

## Sources

The controls were drawn from these sources. "Read" means the primary source
was opened.

| Source | Version | How it was read |
|---|---|---|
| NSA/CISA Kubernetes Hardening Guidance | v1.2, August 2022 | Read in full |
| CIS Kubernetes Benchmark | v2.1.0 | Not read (needs registration). Numbers come from RKE2's hardening guide and kube-bench's `rke2-cis-1.9` |
| RKE2 hardening guide and CIS self-assessment | CIS 2.0 guide, RKE2 1.35 to 1.37 | Read in full |
| DISA STIG for RKE2 / for Kubernetes | V2R7 / V2R6, 2026 | Rule titles read / rules parsed |
| Kubernetes Pod Security Standards and security checklist | Documentation for 1.38 | Read |
| BSI IT-Grundschutz APP.4.4 and SYS.1.6 | Edition 2023 | Read in full |
| NIS2 Directive (EU) 2022/2555 and Implementing Regulation (EU) 2024/2690 | In force | Relevant articles and annex read |
| EU Cyber Resilience Act (EU) 2024/2847 | | Relevant articles and annexes read |
| ISO/IEC 27001:2022 Annex A | 2022 | Not read (paywalled); control numbers and titles checked against a public list |
| OWASP Kubernetes Top 10; Microsoft Threat Matrix for Kubernetes | 2025; undated | Read |

The sources are not current with each other: Kubernetes is at 1.38, CIS v2.1.0
covers 1.36 and 1.37, kube-bench's newest RKE2 configuration is
`rke2-cis-1.9` and the NSA/CISA guide is from 2022. And there is no European
standard written for Kubernetes except the two BSI modules; NIS2 and ISO 27001
ask for outcomes, not settings, so that mapping is HKC's own work.

## What HKC does not deliver

Asked for by NIS2, ISO 27001, BSI or the CRA and not something software can
do: risk management, security policy and training; incident handling and
NIS2's reporting deadlines; multi-factor authentication and the identity
provider itself; access reviews; retention periods and recovery targets;
where logs and backups are stored and who reads the alerts; supplier
assessment, penetration tests and change management. See
[Your job as the operator](../operator-responsibilities.md).

Considered and not in this version: pods in their own user namespace,
sandboxed runtimes, dedicated nodes per sensitivity level, node attestation
and a 24-hour pod lifetime. BSI asks for these only at its elevated level.
