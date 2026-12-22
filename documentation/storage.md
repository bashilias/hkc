# Storage

HKC installs Longhorn, so the cluster has persistent volumes from the first
run. Every volume is encrypted. Longhorn is on by default
(`hkc_longhorn_enabled`), because a cluster that is ready to use needs
volumes. The settings were researched against Longhorn 1.13.1.

Backups and restores have their own page: [Backup and restore](backup-and-restore.md).

## Why Longhorn

Longhorn runs inside the cluster, replicates each volume across nodes,
encrypts volumes with LUKS2 through the CSI driver and backs them up to
S3-compatible storage. It needs no external storage system. The other options
considered are on the [Components](components.md) page.

## What HKC sets

| Setting | Value | Why | Control |
|---|---|---|---|
| Node packages | `open-iscsi`, `nfs-client`, `cryptsetup`, `device-mapper`, installed in the same transactional run as RKE2 | What Longhorn's v1 data engine needs on the node. One snapshot, one reboot. Leap Micro 6.2 ships `kernel-default`, which has `iscsi_tcp` | |
| Kernel modules | `iscsi_tcp`, `dm_crypt` loaded at boot | iSCSI attaches volumes; dm-crypt opens encrypted ones | `SEC-8` |
| `iscsid` | Enabled and running | Longhorn attaches every volume over iSCSI on the node | |
| The chart | Version and SHA-256 pinned, downloaded by Ansible, handed to RKE2's Helm controller inline | Every download is pinned and verified; no chart repository is contacted at run time | `SC-4` |
| `hkc-encrypted`, the only default StorageClass | LUKS2 with one cluster-wide key (`hkc_longhorn_crypto_key`); Longhorn's own default class off | A stolen disk or node gives no workload data. The key comes from your vault because backups of these volumes are encrypted with it: a key kept only in the cluster would make them useless once the cluster is gone | `SEC-8` |
| The key's Secret | Applied with kubectl over stdin, logging off; compared before writing | Never written to a file on the node; in etcd it is encrypted like every Secret | `SEC-3`, `SEC-8` |
| `csi.allowControllerSecretAccess` | `false` | Otherwise the CSI controller may read every Secret in the cluster; only the nodes need the key | `SEC-6` |
| `hkc_longhorn_replicas` | 3 | One copy per node on three nodes | `DR-3` |
| Usage metrics and upgrade checker | Off | Nothing leaves the cluster unless you choose it | `NET-3` |
| `longhorn-system` pod security | `privileged`, allowed because it is a platform namespace | Longhorn's manager, CSI plugin and instance managers must be privileged | `WL-2` |
| Network rules | Longhorn's own NetworkPolicies, plus `hkc-longhorn`: within the namespace, from the local node (iSCSI and health probes), from the API server and other nodes (`remote-node`) to the webhooks (9501, 9502), from other nodes to NFS (2049); out to the namespace and the API server and to the backup target when one is set | The default deny applies here too; these are the connections Longhorn needs | `NET-2` |
| The web UI | Not run (`longhornUI.replicas: 0`) | It has no login, HKC does not expose it and not running it means one service account token fewer | `IAM-8` |
| `nodeDrainPolicy` | `block-if-contains-last-replica`; on a single node `allow-if-replica-is-stopped` | A node may not drain while it holds a volume's last healthy replica. On one node that is every volume, so kured could never reboot it; there the drain may go once the volume has stopped | `UPD-2`, `DR-3` |

The audit checks that the default StorageClass encrypts
(`default-storage-encrypted`). The VM test writes to a volume and checks on
the node that it is a LUKS2 device.

## Using it

Ask for a PersistentVolumeClaim without a `storageClassName`; you get an
encrypted volume. The [Deploying workloads](deploying-workloads.md) page has
a full example.

Generate a key once and keep it in your vault:

```sh
openssl rand -base64 48
```

It must be at least 32 characters. **Keep a copy outside the cluster**:
without it, no backup can be restored.

## Known risk: open-iscsi

Leap Micro 6.2 ships open-iscsi 2.1.12. Longhorn issue
[#13733](https://github.com/longhorn/longhorn/issues/13733) reports that nodes
upgraded from 2.1.11 to 2.1.12 with volumes attached can no longer attach
them; open-iscsi 2.1.13 fixes it. A fresh install on 2.1.12 is not the
reported case and passes the VM test. Before a node's open-iscsi package
changes, drain it.

## Known SELinux denial

`iscsid` is refused reading the metadata of the device-mapper devices that
encrypted volumes create. Leap Micro's policy has no rule for it, it has no
effect and the audit reports it without failing. See
[The audit](the-audit.md#selinux-accepted-denials).
