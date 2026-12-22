# Your job as the operator

HKC hardens the cluster. It cannot run your organisation. Some controls are
technical but need something only you have, such as an identity provider or
backup storage. Others are not technical at all. This page lists both, so
nothing falls between HKC and you.

The audit marks the technical ones as `operator`, never as passed, until you
provide what is missing.

## Things HKC needs from you

| What | Why | Where |
|---|---|---|
| Machines running Leap Micro 6.2, with a named admin user, an SSH key and sudo | HKC starts from reachable nodes; it does not create them | Your platform: bare metal, hypervisor or cloud |
| The administration networks | Only these reach SSH and the API | `hkc_admin_cidrs` |
| A vault | Keys and credentials never go in plain text | Ansible Vault or your secrets store |
| The volume encryption key, kept outside the cluster | Volume backups are unreadable without it | `hkc_longhorn_crypto_key` |
| An identity provider with multi-factor sign-in | Kubernetes cannot revoke certificates or enforce MFA | `hkc_oidc_*`; MFA in the provider. See the [Entra ID](how-to/sign-in-with-entra-id.md) and [LDAP](how-to/sign-in-with-ldap.md) guides |
| S3-compatible storage for backups | Backups on the cluster die with the cluster | `hkc_etcd_s3`, `hkc_longhorn_backup` |
| A log receiver (syslog over TLS, or OpenTelemetry) | Logs on the node can be lost or changed with the node | `hkc_log_destination` |
| TLS certificates for your applications | HKC serves HTTPS but does not issue certificates | A TLS Secret per Ingress, or a tool such as cert-manager |
| A load balancer or DNS in front of the nodes, if you want one | HKC configures the nodes, not your network | `hkc_ingress_cidrs` to narrow ports 80 and 443 to it |
| Disk encryption on the nodes | It needs a way to unlock at boot that depends on your hardware | When you install Leap Micro |

## Things you do on a running cluster

- **Run the audit regularly** and act on failures and `operator` results.
- **Write NetworkPolicies** for your applications; everything starts closed.
- **Grant access** through RBAC to identity-provider groups. Keep
  cluster-admin to a short, documented list and review who has what.
- **Decide on exceptions** (the namespace labels in
  [Deploying workloads](deploying-workloads.md)) and record why.
- **Choose signature policies** for the namespaces whose images must be
  signed ([Supply chain](supply-chain.md#image-signatures)).
- **Read the vulnerability reports** and update images
  ([Reading Trivy reports](how-to/read-trivy-reports.md)).
- **Watch the runtime events** at your log receiver
  ([Reading Tetragon events](how-to/read-tetragon-events.md)).
- **Guard the break-glass credential.** `/etc/rancher/rke2/rke2.yaml` on the
  servers is all-powerful and cannot be revoked. Use it only when sign-in
  through your identity provider doesn't work.
- **Configure sudo.** HKC requires sudo for the admin user but leaves its
  configuration to you. Leap Micro's default lets a user run commands as root
  with the root password.
- **Set the reboot window** so kured reboots nodes when it suits you
  ([how-to](how-to/set-the-reboot-window.md)).
- **Plan minor upgrades** of RKE2 ([how-to](how-to/upgrade-rke2.md)).
- **Drain a node before its open-iscsi package changes.** A known Longhorn
  issue affects nodes upgraded from open-iscsi 2.1.11 to 2.1.12 with volumes
  attached ([Storage](storage.md#known-risk-open-iscsi)).
- **Test restores** in your own environment, from your own off-site storage
  ([Backup and restore](backup-and-restore.md)).

## Things no software can do for you

Standards such as NIS2 and ISO 27001 ask for these and HKC does not deliver
them:

- risk management, security policy and staff training;
- incident handling, including NIS2's reporting deadlines (early warning
  within 24 hours, notification within 72 hours, final report within a month);
- access reviews and who may approve administrator access;
- retention periods, recovery time and recovery point targets;
- where logs and backups are stored and who reads the alerts;
- supplier assessment, penetration tests and change management.

HKC's audit report is evidence for the technical controls. It is one input to
your compliance, not the whole of it. See [Compliance](compliance/README.md).
