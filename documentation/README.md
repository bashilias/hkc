# HKC documentation

HKC builds a hardened RKE2 cluster on openSUSE Leap Micro in one Ansible run,
and proves the hardening with an audit. These pages explain what it does, why and how to run it.

## Start here

- [What HKC is](what-is-hkc.md): what it does, who it is for and what it
  deliberately does not do.
- [Getting started](getting-started.md): requirements, an inventory, the
  first run and what you get.
- [Tips and tricks](tips.md): the few things that matter most.

## Understand it

- [How it works](how-it-works.md): the playbooks and the run, node by node.
- [Components](components.md): what HKC installs, why each was chosen and
  what was left out.
- [Security model](security-model.md): who HKC defends against, the published
  exceptions and its honest limits.
- [Your job as the operator](operator-responsibilities.md): what stays with
  you.

## Reference

- [Configuration](configuration.md): every setting, its default and why.
- [Hardening, setting by setting](hardening.md): what HKC fixes on the node,
  in RKE2 and in the API server.
- [The audit](the-audit.md): running it, reading the report, the published
  exceptions.
- [Versions and release notes](versions.md): what this release was tested
  with.

## Topics

- [Cluster layout](cluster-layout.md): servers, agents and joining.
- [Network traffic](network-traffic.md): default deny, the policies you need,
  the host firewall.
- [Deploying workloads](deploying-workloads.md): the rules, a complete
  example, exceptions.
- [Storage](storage.md): Longhorn and encrypted volumes.
- [Backup and restore](backup-and-restore.md): etcd snapshots and volume
  backups.
- [Updates, reboots and upgrades](updates-and-upgrades.md): daily updates,
  kured, minor upgrades.
- [Logging](logging.md): the API audit log and sending logs off the cluster.
- [Runtime detection](runtime-detection.md): Tetragon and its rules.
- [Supply chain](supply-chain.md): registry allowlist, signatures, scanning.
- [The Rancher add-on](rancher.md): off by default and its known risks.

## How-to guides

- [Signing in with Microsoft Entra ID](how-to/sign-in-with-entra-id.md)
- [Signing in with LDAP or Active Directory](how-to/sign-in-with-ldap.md)
- [Reading Tetragon events](how-to/read-tetragon-events.md)
- [Finding logs](how-to/find-logs.md)
- [Reading Trivy reports](how-to/read-trivy-reports.md)
- [Why was my image rejected?](how-to/why-was-my-image-rejected.md)
- [What kured does and setting the reboot window](how-to/set-the-reboot-window.md)
- [Upgrading RKE2](how-to/upgrade-rke2.md)
- [Adding or removing a node](how-to/add-or-remove-a-node.md)

## Compliance

- [Overview](compliance/README.md): how the mapping works and what it is
  not.
- [Control catalogue](compliance/controls.md)
- [CIS mapping](compliance/cis.md)
- [NIS2 mapping](compliance/nis2.md)
- [BSI and ISO 27001](compliance/bsi-and-iso.md)

## Testing and development

- [Manual testing guide](testing-guide.md): testing HKC by hand on real VMs.
- [For developers](development.md): layout, lint, the VM test, the rules for
  a change.
