# Tips and tricks

The few things that matter most, learned the hard way.

- **Keep the join token and the volume key off the nodes.** Set
  `hkc_rke2_token` from your vault (or copy
  `/var/lib/rancher/rke2/server/token` into it after the first run) and keep
  `hkc_longhorn_crypto_key` there too. Without the token you cannot restore
  onto a new server; without the key, no volume backup can be read.
- **Get etcd snapshots off the nodes.** Set `hkc_etcd_s3`. A snapshot that
  lives only on the servers dies with them. Use a bucket that encrypts at
  rest: Kubernetes objects other than Secrets are plain inside a snapshot.
- **Encrypt the node disks when you install Leap Micro** (LUKS, unlocked by
  TPM or at the console). HKC cannot do it for you and it is the only
  protection for everything on the node's disk that is not a Secret or a
  volume.
- **Set the reboot window.** kured may reboot nodes at any time by default.
  Set `hkc_kured_start_time`, `hkc_kured_end_time` and
  `hkc_kured_reboot_days` (in UTC) to your maintenance window
  ([how-to](how-to/set-the-reboot-window.md)).
- **Give applications two replicas and a PodDisruptionBudget.** Then reboots
  and upgrades pass without downtime. With one replica, every node reboot is
  an outage.
- **Small or slow nodes: `export ANSIBLE_TIMEOUT=30`.** A node busy starting
  RKE2 can take longer than Ansible's default to answer, which Ansible counts
  as unreachable and does not retry.
- **The first server needs the most memory.** It runs every component alone
  until the others join. Give it room, especially on a first build.
- **Use three servers, not two.** Two servers survive no more failures than
  one. Keep the number odd.
- **Allow your registries before your first deployment.** Add them to
  `hkc_image_registries_extra`, each ending in `/`, or every pod is refused
  ([why](how-to/why-was-my-image-rejected.md)).
- **Quote the RKE2 version**: `hkc_rke2_minor: "1.37"`. Unquoted, YAML turns
  `1.40` into `1.4`; the role refuses it.
- **Run the audit after every change** and keep the reports. They are your
  evidence and a changed result is the fastest way to spot drift.
- **SSH with many keys in your agent?** sshd allows three attempts. Use
  `-o IdentitiesOnly=yes -i <key>` (in Ansible: `ansible_ssh_common_args`).
- **Keep the break-glass kubeconfig for emergencies.**
  `/etc/rancher/rke2/rke2.yaml` cannot be revoked; sign in through your
  identity provider for daily work.
