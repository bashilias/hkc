# Hardening, setting by setting

What HKC sets on the node, in RKE2 and in the API server without a variable,
and why. Variables are in the [configuration reference](configuration.md);
network rules are in [Network traffic](network-traffic.md); each component's
own settings are on its page ([Storage](storage.md), [Logging](logging.md),
[Runtime detection](runtime-detection.md), [Supply chain](supply-chain.md),
[Updates and upgrades](updates-and-upgrades.md), [Rancher](rancher.md)).

The control IDs in the last column are those of the
[control catalogue](compliance/controls.md); the audit report uses them too.

## Node checks

The role checks these and never fixes them, because each is a property of
how the node was installed, not something to repair from outside.

| Check | Why | Control |
|---|---|---|
| The OS is `opensuse-leap-micro` or `sl-micro` | The only systems HKC is built for | |
| `/` is mounted read-only | HKC relies on transactional updates and rollback. A writable system is a different OS than the one tested | `NODE-1` |
| SELinux is enforcing | The container boundary relies on it. The role never switches SELinux on or off: a node that is not enforcing is a node someone changed | `NODE-2` |
| Ansible connects as a named user, not root and that user has an SSH key | The role turns off root and password login over SSH; checking first means it cannot lock out the session that runs it. A named user per administrator also gives accountability (NIS2 annex 11.3, 11.5) | `NODE-10` |
| `hkc_admin_cidrs` is set and Ansible connects from one of those networks | The host firewall lets only these networks reach SSH | `NODE-9` |
| With more than one node, `hkc_node_cidrs` is set | Otherwise a joining node could not reach the first server through the host firewall | `NODE-9` |

## Installing RKE2

| Choice | Why |
|---|---|
| Rancher's RPM repository, not RKE2's install script | On Leap Micro the script picks a tarball, which does not install RKE2's SELinux policy. The RPM `rke2-common` requires `rke2-selinux`. Packages are signed; a tarball piped to a shell is not |
| The repository's `slemicro` build, also on Leap Micro | The `microos` build of `rke2-selinux` 0.24 contains a policy module in format version 24; Leap Micro 6.2's SELinux tools read only up to version 22, so the module never loads and every RKE2 pod fails to start. The `slemicro` build contains a version 21 module, which loads. To revisit when Leap Micro's SELinux tools are updated |
| `gpgcheck=1` and `repo_gpgcheck=1`, key vendored and fingerprint-checked | Both packages and repository metadata must be signed (`SC-4`). No `--gpg-auto-import-keys`, which would accept whatever key a repository offers |
| `transactional-update run zypper install`, then one reboot | The system partition is read-only: packages go into a new snapshot that becomes active after the reboot. Everything (RKE2 and Longhorn's packages) goes in one snapshot |
| A success line printed from inside the snapshot, up to three attempts | `transactional-update` exits 0 even when the command inside fails and then makes the incomplete snapshot the default. A stalled download once left a node rebooted without RKE2. The role looks for its own line and retries |
| The role checks that the `rke2` SELinux module is loaded | The package manager reports success even when the module fails to load; the failure would otherwise show only as pods that never start (`NODE-2`) |
| RKE2 started without waiting, then up to 15 minutes for it to come up | RKE2's unit has no start timeout: a failing start would block the run forever. The first start pulls every image |

## What RKE2's CIS profile needs

| Setting | Why | Control |
|---|---|---|
| A system user and group `etcd`, on servers | With `profile: cis`, RKE2 runs etcd as this user and refuses to start without it | `NODE-4`, `SEC-5` |
| `/etc/sysctl.d/60-rke2-cis.conf`, copied from RKE2's own `/usr/share/rke2/rke2-cis-sysctl.conf` | RKE2 checks these kernel values at start-up and refuses to start if they differ. Copying RKE2's file means the values follow RKE2 | `NODE-3` |

## RKE2's configuration (`/etc/rancher/rke2/config.yaml`)

The file is mode `0600`: on joining nodes it holds the join token.

| Setting | Value | Why | Control |
|---|---|---|---|
| `profile` | `cis` | RKE2's own hardening: pod security `restricted`, network policies for its namespaces, audit log flags, file permissions. Without it, pod security is `privileged` | `CP-1`, `WL-1` |
| `selinux` | `true` | Runs containers with SELinux labels. Off by default in RKE2 | `NODE-2` |
| `cni` | `cilium` | See [Components](components.md#cilium) | `NET-1` |
| `disable` | `rke2-security-responder` | RKE2 1.37 installs a job that sends cluster metadata (versions, node counts) to a SUSE service every 8 hours and gets security advisories back. A hardened cluster sends nothing you did not choose and the `kube-system` egress rule would block it anyway. Follow advisories through SUSE's and RKE2's release channels | `NET-3` |
| `write-kubeconfig-mode` | `"0600"` | The admin kubeconfig is readable by root only | `IAM-3`, `NODE-6` |
| `secrets-encryption-provider` | `secretbox` | Secrets in etcd are encrypted with XSalsa20-Poly1305 (authenticated) instead of RKE2's default AES-CBC, which Kubernetes' documentation rates as weak. RKE2 1.37 labels the option experimental, so the VM test checks etcd holds only `secretbox` ciphertext, rotates the key and reads the Secret back. Applies when the cluster is created; what changing it on an existing cluster does has not been tested | `SEC-3`, `SEC-4` |
| `pod-security-admission-config-file` | HKC's own file, below | See "Pod security" | `WL-1` |
| `audit-policy-file` | HKC's own policy | RKE2's policy logs nothing; see [Logging](logging.md) | `LOG-1` |
| `etcd-snapshot-*` | Every 6 hours, 28 kept, compressed | See [Backup and restore](backup-and-restore.md) | `DR-1` |
| `kube-apiserver-arg: enable-admission-plugins` | `NodeRestriction,DenyServiceExternalIPs` | Replaces RKE2's value, so it repeats `NodeRestriction` (kubelets change only their own node and pods). Adds `DenyServiceExternalIPs`, which blocks Service `externalIPs`: they let a namespace user intercept traffic to any address (CVE-2020-8554) | `CP-4`, `NET-7` |
| `kube-apiserver-arg: tls-min-version` | `VersionTLS12` | No TLS 1.0 or 1.1. RKE2's profile already sets the API server's cipher suites | `CP-5` |
| `kube-apiserver-arg: authentication-config` | Only with an OIDC issuer | See [Signing in with Entra ID](how-to/sign-in-with-entra-id.md) | `IAM-1` |
| `kubelet-arg: seccomp-default=true` | | Pods that set no seccomp profile get the runtime's default profile instead of none. RKE2's profile leaves it off. Pods that set a profile keep theirs | `NODE-8` |
| `kubelet-arg: pod-max-pids`, `image-gc-*`, `tls-cipher-suites` | From the variables | See the [configuration reference](configuration.md#node-and-kubelet) | `NODE-7`, `UPD-4`, `CP-5` |
| `kubelet-arg: tls-min-version` | `VersionTLS12` | Go's default is already 1.2; setting it makes the choice visible and auditable | `CP-5` |

### Admission plugins CIS leaves to a decision

| Plugin | Decision | Why |
|---|---|---|
| `DenyServiceExternalIPs` | On | See above. Nothing in HKC uses `externalIPs` |
| `EventRateLimit` | Off | Its configuration API is still alpha. API Priority and Fairness, on by default, already protects the API server from floods of requests, events included |
| `AlwaysPullImages` | Off | It exists so one namespace cannot run another's private image from a node's cache. Kubernetes 1.37's kubelet does that check itself (`KubeletEnsureSecretPulledImages`, beta and on by default); the audit checks it is not turned off. `AlwaysPullImages` would make every pod start depend on the registry, for no extra protection |

### Already set by RKE2's profile

Anonymous requests to the API server are refused (`CP-2`); the audit and the
VM test check that a request without credentials gets HTTP 401. The kubelet
settings RKE2's profile already makes (no anonymous requests, webhook
authorisation, client CA, `protectKernelDefaults`, health endpoint on
localhost) are not repeated; HKC adds only what is missing.

## Certificates

RKE2's certificate authorities last 10 years; leaf certificates last one year
and are renewed when RKE2 restarts, which happens at every update reboot.
`CP-7` asks that no certificate lasts longer than three years, so the CAs are
a **published exception**: replacing a CA on every cluster every few years is
disruptive, the CA keys are readable by root only and `rke2 certificate
rotate-ca` replaces a compromised CA. The audit checks that leaf certificates
last at most 366 days, none expires within 30 days, CAs last at most 3650
days and CA keys are root's only.

## SSH

A drop-in, `/etc/ssh/sshd_config.d/10-hkc.conf`, checked with `sshd -t`
before it is used. sshd takes the first value it reads and this folder comes
before the distribution's defaults. Leap Micro 6.2 allows password and
keyboard-interactive login, root login with a key, X11 forwarding and SHA-1
MACs out of the box.

| Setting | Why | Control |
|---|---|---|
| `PermitRootLogin no` | Administrators log in under their own name and use sudo, so every action has a person behind it | `NODE-10` |
| `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PubkeyAuthentication yes` | Keys only: no password guessing | `NODE-10` |
| `MaxAuthTries 3`, `LoginGraceTime 30` | Fewer guesses per connection, no half-open logins held for minutes. A client with several keys in its agent can hit the limit before its right key: connect with `-o IdentitiesOnly=yes -i <key>` | `NODE-10` |
| `ClientAliveInterval`, `ClientAliveCountMax 2` | Idle sessions close after `hkc_ssh_idle_timeout` | `NODE-10` |
| `X11Forwarding`, `AllowAgentForwarding`, `AllowTcpForwarding`, `PermitTunnel` off | A node is administered, not used as a jump host or desktop; Ansible needs none of them | `NODE-10`, `NODE-12` |
| `Ciphers`, `MACs` | From the variables | `NODE-10`, `CP-5` |

SSH stays on the nodes because Ansible needs it, which is an exception to the
generic Kubernetes STIG. Limiting it to the administration networks is the
host firewall's job. Leap Micro's default sudoers lets any user run commands
as root with the root password (`Defaults targetpw`); HKC leaves sudo to you.

## Other host settings

| Setting | Why | Control |
|---|---|---|
| NetworkManager leaves `cilium_*` and `lxc*` unmanaged | RKE2's known issues: NetworkManager can change routes on the network plugin's interfaces and break pod traffic. Applied before RKE2 starts | `NET-1` |
| chronyd enabled and running | Leap Micro ships it running; HKC keeps it so. Logs from different nodes can only be correlated with synchronised clocks (NIS2 annex 3.2). The audit requires a normal leap status. Time servers: the distribution's pool unless you configure others | `NODE-11` |
| `restorecon` on the folders the role creates before RKE2's first start | Created by Ansible they get the generic label `var_lib_t`, RKE2's folders below inherit it and SELinux then stops the API server from writing its audit log. Only the paths the role creates are relabelled; a recursive run would walk containerd's image store every time | `NODE-2` |
| RKE2's manifests folder: created if missing, not writable by group or others | RKE2 owns the folder and sets its mode itself; forcing `0700` made every second run change it back. The files HKC puts there are `0600` | `CP-9` |

## Pod security (`/etc/rancher/rke2/hkc-pss.yaml`)

RKE2's CIS profile enforces the `restricted` Pod Security Standard in every
namespace. Its own file also exempts `compliance-operator-system` and
`tigera-operator`. Those namespaces don't exist on an HKC cluster, so anyone
allowed to create a namespace could create one with either name and run
privileged pods in it. HKC's file is the same except that it exempts only
`kube-system`. The VM test tries a privileged pod in a namespace called
`tigera-operator` and expects a refusal. The API server reads this file at
start only, so a change restarts RKE2.

## Admission policies

Kubernetes' built-in `ValidatingAdmissionPolicy` and `MutatingAdmissionPolicy`,
so no extra component runs. Each refusal starts with `HKC:` and names its
control. How to live with them: [Deploying workloads](deploying-workloads.md).

| Policy | What it does | Why | Control |
|---|---|---|---|
| `hkc-restrict-service-exposure` | No NodePort or LoadBalancer services and no external IPs, except in namespaces labelled `hkc-allow-service-exposure=true` | Traffic from outside comes in through the ingress, with TLS. A NodePort opens a port on every node, past the host firewall's intent | `NET-7` |
| `hkc-workload-rules` | Every container has a read-only root file system, a non-zero group, CPU and memory requests and a memory limit. Namespaces labelled `hkc-workload-exception=true` are exempt and listed by the audit | A read-only root stops a compromised program from changing itself; group 0 gives access to files owned by root's group; requests and limits stop one pod from starving the node. No CPU limit: it throttles bursts without protecting anyone | `WL-3`, `WL-4`, `WL-6` |
| `hkc-no-pods-in-builtin-namespaces` | No pods in `default` or `kube-public` | Workloads belong in namespaces of their own, where policies apply | `WL-5` |
| `hkc-no-long-lived-tokens` | No Secrets of type `kubernetes.io/service-account-token`. With Rancher on, allowed in `fleet-local` and namespaces named `cluster-fleet-local-*`, for Fleet's local agent | Such a token never expires. Pods get short-lived tokens automatically; outside tools use `kubectl create token` | `IAM-7` |
| `hkc-default-sa-no-token` (mutating) | Every service account named `default` gets `automountServiceAccountToken: false`, when created and on every change. A role task does the same once for accounts that existed before | Every pod in a namespace shares the default account; a token there hands any compromised pod whatever rights someone later grants that account | `IAM-6` |
| `hkc-no-default-token` | A pod on the default service account may not ask for its token | Closes the one way around the setting above. The workload exception label does not lift it | `IAM-6` |
| `hkc-pod-security-labels` | Outside the system and platform namespaces, a namespace may not set its pod security label to anything but `restricted`, nor pin an older version | A namespace label overrides the cluster's default; without this rule anyone allowed to label a namespace could allow privileged pods in it | `WL-1` |
| `hkc-image-registries` | Images only from approved registries | See [Supply chain](supply-chain.md) | `SC-1` |

Which namespaces they skip: the default-account mutation applies everywhere,
`kube-system` included. The registry allowlist skips only `kube-system`, so it
also covers the platform namespaces (Longhorn, Tetragon and the rest). The
others skip `kube-system` and the platform namespaces
(`hkc_platform_namespaces`); `hkc-no-pods-in-builtin-namespaces` applies only
to `default` and `kube-public`.

## Not set, on purpose

- **Sudo.** HKC needs it for the admin user but leaves its configuration to
  you.
- **Disk encryption on the node** (`NODE-13`). It needs a way to unlock at
  boot that depends on your hardware. Set it up when you install Leap Micro.
- **Resource requests for Tetragon.** The chart sets none; numbers should be
  measured on a loaded cluster first.
