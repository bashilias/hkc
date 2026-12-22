# How HKC works

## The shape

HKC is one Ansible role, `bashilias.hkc.hkc` and three playbooks that come
with the collection:

| Playbook | What it does |
|---|---|
| `bashilias.hkc.site` | Builds the cluster, or brings it back to HKC's settings, or upgrades it |
| `bashilias.hkc.audit` | Audits every node and writes one report per node |
| `bashilias.hkc.remove_node` | Takes one node out of the cluster |

The inventory decides each machine's part. Hosts in the group `hkc_servers`
run the control plane and etcd (and workloads); hosts in `hkc_agents` run
workloads only. The first host in `hkc_servers` starts the cluster and the
others join through it.

The role works over SSH, as a named admin user with sudo and does two kinds
of work:

- **On the node:** packages, SSH settings, kernel settings, the update and
  reboot settings, RKE2's configuration file.
- **In the cluster:** Kubernetes manifests placed in RKE2's manifests folder,
  `/var/lib/rancher/rke2/server/manifests`, on every server. RKE2 applies
  everything in that folder and keeps it applied. If someone deletes or edits
  one of HKC's policies, RKE2 puts it back, so the cluster corrects drift on
  its own between runs.

Secrets are the exception. The volume encryption key, S3 credentials, the
log destination's settings and Rancher's certificate and first password are
applied with `kubectl` over standard input, with logging off, from the first
server only. They are never written to a file on the node or shown in
Ansible's output and in etcd they are encrypted like every Secret.

Helm charts are downloaded by Ansible with a pinned version and SHA-256 and
handed to RKE2's Helm controller inline. No chart repository is contacted
when RKE2 applies them.

## One node at a time

`site.yml` runs with `serial: 1` and `order: inventory`: the first server,
then the other servers, then the agents. Each node is finished and Ready
before the next one starts, so a failure stops at one node instead of
breaking all of them. Upgrades use the same order, which is the order RKE2
documents: the control plane is never older than the kubelets.

## What one run does on a node, in order

| Step | What happens | Where |
|---|---|---|
| 1. Check the node | Stops unless the node is Leap Micro or SLE Micro, its system partition is read-only, SELinux is enforcing, Ansible connects as a named non-root user with an SSH key and that connection comes from one of `hkc_admin_cidrs`. With more than one node, `hkc_node_cidrs` must be set | `tasks/node.yml` |
| 2. Prepare the host | Keeps NetworkManager away from Cilium's interfaces, hardens SSH (the new file is checked with `sshd -t` before use), keeps the clock synchronised | `tasks/host.yml` |
| 3. Add the package repositories | Rancher's signed RPM repository for the RKE2 minor version in `hkc_rke2_minor`, with a vendored signing key. When that version is newer than the installed one, the upgrade checks of step 4 run first, so the nightly update never sees a version that was refused or is not published | `tasks/rke2.yml` |
| 4. Upgrade, if asked | If RKE2 is installed and older than `hkc_rke2_minor`, checks the step and that the new version is published (before the repository file changes), then upgrades this node: drain, new snapshot, reboot, check, uncordon. A node an earlier upgrade left cordoned is put back into service. See [Updates and upgrades](updates-and-upgrades.md) | `tasks/upgrade.yml` |
| 5. Install packages | Installs `rke2-server` or `rke2-agent` (plus Longhorn's node packages) into a new snapshot with `transactional-update`, then **reboots once** into it. Later runs skip this when nothing is missing | `tasks/rke2.yml` |
| 6. Verify SELinux | Checks that RKE2's SELinux policy module actually loaded; the package manager reports success even when it didn't | `tasks/rke2.yml` |
| 7. Prepare for the CIS profile | On servers, creates the `etcd` user; on every node, installs the kernel settings RKE2's CIS profile requires | `tasks/rke2.yml` |
| 8. Write RKE2's configuration | `config.yaml`; on servers also the pod security configuration, the API audit policy and, if set, the OIDC sign-in configuration. A joining node gets the join token, read from the first server over Ansible's connection and never logged | `tasks/rke2.yml` |
| 9. Write the cluster manifests (servers) | Cilium and Traefik settings, network rules, admission policies, host firewall | `tasks/rke2.yml` |
| 10. Start RKE2 | Starts it, or restarts it if its configuration changed and waits up to 15 minutes until systemd reports it up and the node is Ready. The first start pulls every image, which takes a while | `tasks/rke2.yml` |
| 11. Finish in the cluster (first server) | Stores the etcd S3 settings if set; makes sure every namespace's `default` service account mounts no token | `tasks/rke2.yml` |
| 12. Storage | On every node: loads iSCSI and dm-crypt, starts `iscsid`. On servers: installs Longhorn with its encrypted StorageClass and, if set, nightly backups | `tasks/storage.yml` |
| 13. Logs | If `hkc_log_destination` is set: Fluent Bit on every node. If not: removes it if it was there | `tasks/logging.yml` |
| 14. Runtime detection | Tetragon on every node, with HKC's three starting rules | `tasks/tetragon.yml` |
| 15. Updates and reboots | Hands reboots after updates to kured, keeps the daily update timer on, turns Leap Micro's own reboot manager off; installs kured | `tasks/updates.yml` |
| 16. Supply chain (servers) | Checks the registry list, installs policy-controller and your signature policies, installs Trivy Operator | `tasks/supply-chain.yml` |
| 17. Rancher, if on | Checks its settings, creates its namespaces and Secrets, installs it and waits for it | `tasks/rancher.yml` |

Steps 13 to 17 each depend on a switch (`hkc_log_destination`,
`hkc_tetragon_enabled`, `hkc_kured_enabled`, `hkc_policy_controller_enabled`
and `hkc_trivy_enabled`, `hkc_rancher_enabled`); see the
[configuration reference](configuration.md).

Step 1 is there to protect you. The role turns off root login and password
login over SSH and the host firewall lets only your administration networks
reach SSH. If Ansible itself connected as root, with a password, or from
another network, the run would lock itself out. So the role checks first and
stops with a clear message.

## Running it again

The role is idempotent. A second run on a healthy cluster reports zero
changes; the VM test checks exactly that. A run on a cluster where someone
changed a setting puts it back. That makes "run the playbook again" a safe
answer to "is this cluster still as HKC built it?". The audit gives the
written answer.

## Switching a component off

Setting `hkc_tetragon_enabled`, `hkc_kured_enabled`,
`hkc_policy_controller_enabled`, `hkc_trivy_enabled`, `hkc_longhorn_enabled`
or `hkc_rancher_enabled` to `false` on an existing cluster stops the role from
managing that component. It does **not** remove it: its manifest stays in
RKE2's manifests folder. The log sender is the one exception; removing
`hkc_log_destination` uninstalls it. To remove another component, delete its
`HelmChart` in `kube-system` and its file in the manifests folder on every
server and read the component's own page first:
[supply chain](supply-chain.md#switching-a-component-off) and
[Rancher](rancher.md#switching-it-off) have extra steps.

## The audit

`playbooks/audit.yml` checks the running cluster and writes a JSON report per
node. It changes nothing except its own working folder on each node,
`/var/lib/hkc/audit`. See [The audit](the-audit.md).

## How the pipeline proves it

On every push to `main`, every pull request and every night, the pipeline
lints the repository and builds a real single-node cluster in a virtual
machine, then tries to break it. A cluster of three servers and an agent
runs the same test on a developer's machine, because it needs more memory
than GitHub's runner has. The test is `tests/vm/run.sh`; see
[For developers](development.md). In short:

1. Boot a clean Leap Micro 6.2 VM from the official image, after checking the
   image's signature and checksum.
2. Run the playbook twice. The second run must change nothing.
3. Run the audit exactly as you would. It must pass.
4. Probe from outside the VM: root cannot log in over SSH; the API answers
   but the kubelet port is dropped; Traefik serves HTTPS, redirects HTTP and
   refuses TLS 1.1.
5. Try the controls that can only be proven by trying: secrets encryption and
   key rotation, network rules, workload and token rules, a sample
   application under every rule.
6. Restore the cluster from an etcd snapshot, then run the audit again.
7. Let kured reboot nodes while an application keeps answering.
8. Back up a volume to a local S3 server and restore it.
9. Check the API audit log, the log sender (including an outage), Tetragon's
   rules, the supply chain rules and OIDC sign-in.
10. Break the node on purpose: switch SELinux to permissive and expect both
    the role and the audit to refuse. A check that cannot fail proves
    nothing.

What the pipeline does not cover yet is listed on the
[versions page](versions.md) and in the [testing guide](testing-guide.md).
