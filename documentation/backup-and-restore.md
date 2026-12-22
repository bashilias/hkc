# Backup and restore

An HKC cluster has three things worth keeping: the cluster's state in etcd,
the data in your volumes and the inventory that built it. HKC takes care of
the first two on the cluster; getting them off the cluster needs storage only
you can provide.

| What | Where it lives | Taken by | Off the cluster |
|---|---|---|---|
| Cluster state (every Kubernetes object) | etcd snapshots on each server | RKE2, every 6 hours, 28 kept | Optional: `hkc_etcd_s3` |
| Volume data | Longhorn backups | Longhorn, nightly at 02:00, 14 kept | Needed for volume backups at all: `hkc_longhorn_backup` |
| How the cluster is built | Your Ansible inventory and vault | You | Your Git repository and secrets store |

The VM test restores both a cluster and a volume on every run, so the
procedures below are tested, not theoretical. The restore of a whole cluster
has run on one and on several servers; a restore onto a *replacement* server
has not been tested.

## Keep two secrets safe, outside the cluster

- **The volume encryption key**, `hkc_longhorn_crypto_key`. Every volume is
  encrypted with it and so is every backup of it. If the key is lost, the
  backups are unreadable.
- **The cluster's join token.** RKE2 needs the original token to restore a
  snapshot on a new server. Set `hkc_rke2_token` from your vault before the
  first run, or copy `/var/lib/rancher/rke2/server/token` from the first
  server into your vault afterwards and set `hkc_rke2_token` to it.

Make sure more than one person can reach both.

## etcd snapshots

RKE2 writes compressed snapshots to `/var/lib/rancher/rke2/server/db/snapshots`
on every server, every 6 hours, keeping 28 (one week). RKE2's own default is
every 12 hours with 5 kept: less than three days to notice a bad change.
Change this with `hkc_etcd_snapshot_schedule` and
`hkc_etcd_snapshot_retention`; the audit checks the configured values
(`etcd-snapshot-schedule`).

A snapshot on a node is lost with the node. To copy every snapshot to
S3-compatible storage, set `hkc_etcd_s3` with the credentials from your vault:

```yaml
hkc_etcd_s3:
  endpoint: s3.example.com
  bucket: hkc-etcd
  access_key: "{{ vault_etcd_s3_access_key }}"
  secret_key: "{{ vault_etcd_s3_secret_key }}"
  # optional: folder, region (default us-east-1), endpoint_ca (PEM)
```

HKC stores these in the Secret `kube-system/hkc-etcd-s3`, not in RKE2's
configuration file. Snapshots contain the cluster's data: Secrets inside are
encrypted, other objects are not. Use a bucket that encrypts what it stores,
and limit who can read it. Without `hkc_etcd_s3` the audit reports
`etcd-snapshots-off-node` as yours (`operator`).

### Restoring the cluster from a snapshot

This replaces the cluster's state with the snapshot: everything created after
it is gone. As root, the steps the VM test runs (`tests/vm/restore.sh` and
`tests/vm/run.sh`), following RKE2's procedure for several servers. On a
single server, skip the steps for the other servers.

1. On every server except the first:

   ```sh
   systemctl stop rke2-server
   ```

2. On the first server:

   ```sh
   systemctl stop rke2-server
   rke2 server --cluster-reset \
     --cluster-reset-restore-path=/var/lib/rancher/rke2/server/db/snapshots/<snapshot>
   systemctl start rke2-server
   ```

   Wait until the node is Ready.

3. On every other server, drop its etcd data and start it again, so it joins
   the restored cluster. Its own data would otherwise bring back the state
   you are undoing.

   ```sh
   rm -rf /var/lib/rancher/rke2/server/db
   systemctl start rke2-server
   ```

4. Once every node is Ready:

   ```sh
   kubectl -n longhorn-system rollout restart daemonset/longhorn-manager
   ```

Agents keep running throughout and reconnect by themselves.

Don't skip step 4. While the API server restarts, Longhorn's manager loses
track of its volumes: they keep working, but snapshots and backups taken
afterwards never become ready. Restarting the manager fixes that and doesn't
touch your data. The VM test found this with Longhorn 1.13.1.

Then run the audit; in the VM test it passes after the restore and the
sample application's volume still holds its data.

During a restore **from S3**, RKE2 cannot read the Secret with the S3
settings, because the cluster isn't running yet. Pass the S3 settings on the
command line instead; RKE2's documentation on etcd snapshots lists the flags.
This path has not been run by the VM test.

## Volume backups

Set `hkc_longhorn_backup` to back up every volume to S3-compatible storage
every night:

```yaml
hkc_longhorn_backup:
  target: "s3://hkc-backups@eu-west-1/"
  endpoint: "https://s3.example.com"
  access_key: "{{ vault_backup_access_key }}"
  secret_key: "{{ vault_backup_secret_key }}"
  # The endpoint's addresses, for the network rule that lets Longhorn out.
  cidrs: ["203.0.113.10/32"]
  # optional: port (default 443), endpoint_ca (PEM)
```

HKC then stores the credentials in the Secret
`longhorn-system/hkc-longhorn-backup`, opens a network rule from Longhorn to
`cidrs` on that port and creates a recurring job, `hkc-backup`, for every
volume. The schedule and retention are `hkc_longhorn_backup_schedule`
(default `0 2 * * *`) and `hkc_longhorn_backup_retain` (default 14). Backups
of encrypted volumes stay encrypted with the volume key. The audit checks
that Longhorn reaches the target and that the job exists
(`volume-backups-scheduled`).

### Restoring a volume

HKC doesn't run Longhorn's web UI, so restore through the Kubernetes snapshot
API. This is how the VM test does it (`tests/vm/backup.sh`).

First, a snapshot class whose snapshots are Longhorn backups. HKC doesn't
create one; add it once:

```yaml
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshotClass
metadata: {name: longhorn-backup}
driver: driver.longhorn.io
deletionPolicy: Delete
parameters: {type: bak}
```

Take a backup of a volume on demand and wait until
`kubectl -n team-a get volumesnapshot data-backup` shows `READYTOUSE true`:

```yaml
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata: {name: data-backup, namespace: team-a}
spec:
  volumeSnapshotClassName: longhorn-backup
  source: {persistentVolumeClaimName: data}
```

Restore it into a new volume:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: data-restored, namespace: team-a}
spec:
  accessModes: [ReadWriteOnce]
  resources: {requests: {storage: 1Gi}}
  dataSource: {name: data-backup, kind: VolumeSnapshot, apiGroup: snapshot.storage.k8s.io}
```

The restored volume is encrypted like every other one.

## Rebuilding from nothing

If the cluster is lost, the inventory and vault rebuild it: install Leap
Micro, run the playbook, then restore etcd and volumes from off-site storage.
That only works if the inventory is complete and in version control and the
vault (the volume key and the join token included) is reachable without the
cluster. This path has not been tested end to end.
