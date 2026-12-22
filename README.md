<p align="center">
  <img src="images/hkc-logo.png" alt="HKC: Hardened Kubernetes Cluster" width="600">
</p>

> [!WARNING]
> HKC is still in beta. Do not use it in production yet. Try it, test it,
> and tell us what breaks.

# HKC: Hardened Kubernetes Cluster

HKC is an Ansible collection that turns freshly installed openSUSE Leap Micro
machines into a hardened RKE2 Kubernetes cluster in one run. Pod traffic is
encrypted and denied by default, pods run under the `restricted` pod
security standard, Secrets and volumes are encrypted, only allowed
registries can supply images and nodes update and reboot themselves one at
a time. The choices are opinionated on purpose: every setting has a written
reason and the [configuration reference](documentation/configuration.md)
gives it.

HKC also proves what it did. Its audit checks every node against HKC's own
controls and the CIS benchmark (through kube-bench), writes a JSON report
per node with references to CIS, NIS2, BSI and ISO 27001 and fails when a
control is not met. HKC installs upstream projects unmodified; what it adds
is the configuration, the policies and the checks.

## What it uses and why

| Component | Why it is there |
|---|---|
| [openSUSE Leap Micro](https://get.opensuse.org/leapmicro/) | Read-only system, SELinux enforcing, updates as snapshots that roll back |
| [RKE2](https://docs.rke2.io/) | Kubernetes with a CIS profile and an SELinux policy built in |
| [Cilium](https://cilium.io/) | Default-deny network policies, WireGuard between nodes, a host firewall |
| [Traefik](https://traefik.io/) | RKE2's ingress, set to HTTPS only with TLS 1.2 or newer |
| [Longhorn](https://longhorn.io/) | Replicated volumes, every one encrypted, with scheduled backups |
| Kubernetes admission policies | Workload and registry rules inside the API server, no extra policy engine |
| [Tetragon](https://tetragon.io/) | Runtime detection: sensitive files, cloud metadata, privilege changes |
| [Fluent Bit](https://fluentbit.io/) | Sends the API audit log and other logs to your own log store |
| [kured](https://kured.dev/) | Reboots nodes after updates, one at a time, inside your window |
| [Sigstore policy-controller](https://docs.sigstore.dev/policy-controller/overview/) | Refuses images without a valid signature, in namespaces you opt in |
| [Trivy Operator](https://aquasecurity.github.io/trivy-operator/) | Scans running images for known vulnerabilities |
| [kube-bench](https://github.com/aquasecurity/kube-bench) | The CIS benchmark, run by the audit next to HKC's own checks |
| [Rancher](https://www.rancher.com/) (optional, off by default) | A web UI for those who want one; read its [known risks](documentation/rancher.md#known-risks) first |

Why each one was chosen and what was left out:
[components](documentation/components.md).

## A first cluster

You need Leap Micro 6.2 machines you can reach over SSH as a named admin
user with a key and sudo and ansible-core 2.18 or newer on your own
machine.

```sh
ansible-galaxy collection install git+https://github.com/bashilias/HKC.git
```

`inventory.yml`:

```yaml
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
    hkc_admin_cidrs: ["198.51.100.0/24"]   # where you and Ansible connect from
    hkc_node_cidrs: ["192.0.2.0/24"]       # where the nodes reach each other
    hkc_longhorn_crypto_key: "{{ vault_hkc_longhorn_crypto_key }}"
    # Registries your own applications pull from, each ending in "/".
    hkc_image_registries_extra: ["registry.example.com/"]
```

The volume key belongs in a vault, never in plain text. Generate one with
`openssl rand -base64 48` and store it as `vault_hkc_longhorn_crypto_key`
with `ansible-vault create group_vars/all/vault.yml`. Keep a copy outside the
cluster: your volume backups are encrypted with it.

Build the cluster, then audit it:

```sh
ansible-playbook -i inventory.yml bashilias.hkc.site --ask-vault-pass
ansible-playbook -i inventory.yml bashilias.hkc.audit --ask-vault-pass
```

The audit writes `hkc-audit/<node>.json` for every node. The full walk
through, including a playbook of your own, is in
[getting started](documentation/getting-started.md).

## Tips

- **Keep the join token, the volume key and etcd snapshots off the nodes.**
  Set `hkc_rke2_token` and `hkc_longhorn_crypto_key` from your vault and
  `hkc_etcd_s3` for snapshots. Without them a lost server means a lost
  cluster.
- **Encrypt the node disks** when you install Leap Micro. HKC cannot do it
  for you.
- **Set the reboot window** (`hkc_kured_start_time`, `hkc_kured_end_time`,
  `hkc_kured_reboot_days`), or kured may reboot a node at any hour.
- **Use three servers** and give the first one the most memory: it runs
  everything alone until the others join.
- **Small or slow nodes:** `export ANSIBLE_TIMEOUT=30` before the run.
- **Run the audit after every change** and keep the reports.

More in [tips and tricks](documentation/tips.md).

## Documentation

Everything lives in [documentation/](documentation/README.md). Good places
to start:

- [What HKC is](documentation/what-is-hkc.md) and
  [how it works](documentation/how-it-works.md)
- [Configuration reference](documentation/configuration.md): every setting,
  its default and why
- [Security model](documentation/security-model.md) and
  [your job as the operator](documentation/operator-responsibilities.md)
- [The audit](documentation/the-audit.md) and the
  [CIS and NIS2 mappings](documentation/compliance/README.md)
- [Deploying workloads](documentation/deploying-workloads.md) under the rules
- [How-to guides](documentation/README.md#how-to-guides): sign-in with Entra
  ID or LDAP, logs, Tetragon events, upgrades, nodes
- [Versions](documentation/versions.md) this release was tested with

To report a vulnerability privately, see [SECURITY.md](SECURITY.md).

## Help

Questions, bugs and ideas: open an issue in the
[GitHub issue section](https://github.com/bashilias/HKC/issues).

## Funding

HKC is built and maintained in spare time. If it is useful to you, you can
support it through GitHub Sponsors: use the Sponsor button on this
repository, or go to
[github.com/sponsors/bashilias](https://github.com/sponsors/bashilias).

## Licence

[Apache-2.0](LICENSE).
