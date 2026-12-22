# Getting started

This page takes you from freshly installed Leap Micro machines to a running,
audited cluster. It assumes you know Ansible and Kubernetes.

## What you need

### The nodes

- **openSUSE Leap Micro 6.2** (or SLE Micro), installed as shipped: system
  partition read-only, SELinux enforcing. The role checks both and stops if
  either is wrong.
- **x86-64.** The RKE2 repository, the kube-bench download and the VM test
  are all x86-64.
- **A named admin user** (not root) with your SSH public key in
  `~/.ssh/authorized_keys` and sudo rights. HKC turns off root and password
  login over SSH, so this user is how you and Ansible get in afterwards. How
  you create it (Combustion, Ignition, by hand) is up to you.
- **Internet access** from the nodes to Rancher's package repository
  (`rpm.rancher.io`), GitHub releases, `helm.cilium.io`, the openSUSE
  update repositories and the image registries (Docker Hub, `quay.io`,
  `ghcr.io`, `mirror.gcr.io`). Air-gapped installs are not supported.
- **Enough memory.** The first server carries every component alone until the
  others join, so it needs the most; in the VM test a first server with less
  than about 5 GB stalled. The VM test gives a single node 6 GB and 4 CPUs,
  and each node of a larger cluster 4.5 GB and 2 CPUs. For a real
  cluster, a starting point (not a measured minimum) is 4 CPUs and 8 GB per
  server; see the [testing guide](testing-guide.md#the-test-cluster) for a
  production-like layout.
- **Three servers for production.** Fewer than three, or an even number and
  the control plane does not survive the loss of one server. The audit fails
  that unless you set `hkc_single_server_ok: true`.

### Your machine

- **ansible-core 2.18 or newer.** The role uses only `ansible.builtin`
  modules; no other collections are needed.
- **A vault** for secrets: Ansible Vault, or whatever your team uses. Never
  put a key or password in plain text in your inventory.
- **An address in `hkc_admin_cidrs`.** The host firewall lets only these
  networks reach SSH and the Kubernetes API and the role refuses to run from
  anywhere else.

## 1. Install the collection

```sh
ansible-galaxy collection install git+https://github.com/bashilias/HKC.git
```

For anything beyond a trial, pin a tag or commit by adding
`,<tag-or-commit>` to the URL, so every run uses the code you reviewed.

## 2. Write the inventory

```yaml
# inventory.yml
hkc_servers:
  hosts:
    server1: {ansible_host: 192.0.2.11}
    server2: {ansible_host: 192.0.2.12}
    server3: {ansible_host: 192.0.2.13}
hkc_agents:
  hosts:
    agent1: {ansible_host: 192.0.2.21}
all:
  vars:
    ansible_user: admin
    # Networks your administrators and Ansible connect from.
    hkc_admin_cidrs: ["198.51.100.0/24"]
    # Networks the nodes reach each other on. Required with more than one node.
    hkc_node_cidrs: ["192.0.2.0/24"]
    # The volume encryption key, from the vault below.
    hkc_longhorn_crypto_key: "{{ vault_hkc_longhorn_crypto_key }}"
```

The first host in `hkc_servers` starts the cluster; keep that order. Joining
nodes reach it at its `ansible_host` (or `hkc_rke2_node_ip`, if you set one).
If the nodes talk to each other on a separate network, set `hkc_rke2_node_ip`
per host; see [Several nodes](cluster-layout.md).

For a one-node trial, put one host in `hkc_servers`, leave out
`hkc_node_cidrs` and add `hkc_single_server_ok: true` and
`hkc_longhorn_replicas: 1`.

If your SSH agent holds several keys, sshd's limit of three attempts can run
out before the right key is tried. Point Ansible at the key, for example
`ansible_ssh_common_args: "-o IdentitiesOnly=yes"` together with
`ansible_ssh_private_key_file`.

## 3. Put the secrets in a vault

Longhorn encrypts every volume and HKC will not install it without a key of
at least 32 characters. Generate one and store it encrypted:

```sh
mkdir -p group_vars/all
openssl rand -base64 48        # copy the output
ansible-vault create group_vars/all/vault.yml
```

In the vault file:

```yaml
vault_hkc_longhorn_crypto_key: "<the generated key>"
```

**Keep a copy of this key outside the cluster**, in your password manager or
secrets store. Volume backups are encrypted with it. Without it, they cannot
be restored.

## 4. The playbook

The collection's own playbook is all you need:

```sh
ansible-playbook -i inventory.yml bashilias.hkc.site --ask-vault-pass
```

If you prefer a playbook of your own, copy what `playbooks/site.yml` does,
including `serial: 1`, so nodes are built one after the other:

```yaml
# site.yml
- name: Build a hardened RKE2 cluster
  hosts: hkc_servers:hkc_agents
  serial: 1
  order: inventory
  become: true
  gather_facts: false
  roles:
    - bashilias.hkc.hkc
```

## 5. Run it

The first run takes a while. Each node reboots once into the snapshot with
RKE2 installed and RKE2's first start pulls every image; the role waits up
to 15 minutes per node. On small or busy machines Ansible can time out
waiting for sudo while RKE2 starts; `export ANSIBLE_TIMEOUT=30` helps.

Run it a second time if you like. It should report no changes.

## 6. Run the audit

```sh
ansible-playbook -i inventory.yml bashilias.hkc.audit --ask-vault-pass
```

One report per node is written to `hkc-audit/<node>.json` in the folder you
ran it from. The playbook fails if any control fails. Expect a few results
marked `operator`, such as sign-in, off-site backups and log shipping you
haven't configured yet. [The audit](the-audit.md) explains how to read it.

## 7. What you get

- An RKE2 cluster with Cilium, Traefik on ports 80 and 443 of every node,
  Longhorn with the default StorageClass `hkc-encrypted`, Tetragon, kured,
  policy-controller and Trivy Operator.
- Every pod outside `kube-system` under pod security `restricted`, HKC's
  workload rules and a network default deny.
- etcd snapshots every 6 hours on each server, a week of them kept.
- Nightly operating system updates, rebooted in by kured one node at a time.

On a server, the admin kubeconfig is at `/etc/rancher/rke2/rke2.yaml`,
readable by root only and kubectl is at `/var/lib/rancher/rke2/bin/kubectl`:

```sh
sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes
```

That credential is the **break-glass account**: all-powerful and impossible
to revoke. Use it to set things up, then let people sign in through your
identity provider (see [Signing in with Microsoft Entra ID](how-to/sign-in-with-entra-id.md)
or [with LDAP or Active Directory](how-to/sign-in-with-ldap.md)). The API on
port 6443 is reachable from `hkc_admin_cidrs`.

Next: [deploy a workload](deploying-workloads.md) and read the
[tips](tips.md).

## Settings you will probably want next

Every setting, its default and its reason are in the
[configuration reference](configuration.md). The ones most people set:

| Setting | What it does |
|---|---|
| `hkc_oidc_issuer_url`, `hkc_oidc_client_id` | Sign-in through your OIDC identity provider |
| `hkc_etcd_s3` | Copies of etcd snapshots to S3-compatible storage |
| `hkc_longhorn_backup` | Nightly volume backups to S3-compatible storage |
| `hkc_log_destination` | Ship logs to your SIEM over syslog-TLS or OpenTelemetry |
| `hkc_kured_start_time`, `hkc_kured_end_time`, `hkc_kured_reboot_days` | The window in which nodes may reboot |
| `hkc_image_registries_extra` | The registries your own images come from |
| `hkc_ingress_cidrs` | Who may reach ports 80 and 443; narrow it to your load balancer |

## When something goes wrong

- **The role stops at a node check.** Read the message: it says which
  property is wrong (OS, read-only, SELinux, SSH user, source address,
  missing `hkc_node_cidrs`).
- **RKE2 does not come up.** On the node: `journalctl -u rke2-server` (or
  `rke2-agent`) and `/var/lib/rancher/rke2/agent/logs/kubelet.log`.
- **The package install or the SELinux module fails.** See
  `/var/log/transactional-update.log`.
- **A component does not start.** See [Finding logs](how-to/find-logs.md).
- **Still stuck?** Open an issue at
  <https://github.com/bashilias/HKC/issues> with the Ansible output. Remove
  addresses and anything else private first. Security problems go through
  [`SECURITY.md`](../SECURITY.md), not a public issue.
