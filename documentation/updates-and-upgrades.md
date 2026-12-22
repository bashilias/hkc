# Updates, reboots and upgrades

Three kinds of change reach a running cluster and HKC handles each
differently:

| Change | Who starts it | How it lands |
|---|---|---|
| Operating system updates and RKE2 patch releases (1.37.4 to 1.37.5) | Leap Micro, every day, unattended | Installed into a new snapshot; kured reboots one node at a time into it |
| A new RKE2 minor version (1.37 to 1.38) | You, by changing `hkc_rke2_minor` | `site.yml` upgrades one node at a time: drain, install, reboot, check, uncordon |
| New versions of the charts HKC pins (Longhorn, Tetragon, Fluent Bit, kured, policy-controller, Trivy, Rancher) | You, by changing their version and checksum in your inventory, or a new HKC release | `site.yml` writes the new chart; RKE2's Helm controller upgrades it |

## Daily updates

Leap Micro installs updates every day into a new snapshot, which becomes
active at the next boot. The running system never changes under you and a
bad update can be rolled back by booting the previous snapshot. HKC keeps
that and hands the reboot to kured.

| Setting | Value | Why | Control |
|---|---|---|---|
| `REBOOT_METHOD` in `/etc/transactional-update.conf` | `kured` | After an update, transactional-update marks the node (`/var/run/reboot-required`) instead of rebooting it | `UPD-2` |
| `transactional-update.timer` | On | Leap Micro's default, kept: updates install unattended | `UPD-2` |
| `rebootmgr.service` | Off | Leap Micro's reboot manager would reboot nodes on its own schedule, several at once | `UPD-2` |
| Snapper | Leap Micro's settings, kept: at most 10 snapshots, at most half the disk, at least 20% kept free, cleaned daily | Every update makes a snapshot; these limits remove old ones without leaving fewer than two to roll back to. The audit checks it (`old-snapshots-removed`) | `UPD-4` |
| Kubelet image garbage collection | Starts at 85% disk use, cleans down to 80% (`hkc_kubelet_image_gc_high`, `_low`) | Old images go before the disk fills | `UPD-4` |

RKE2's packages come from the Rancher repository the role configures, which
points at the pinned minor version only. So patch releases arrive with the
daily update and a new minor version never arrives by surprise. Kubernetes
allows nodes at different patch levels of one minor version, so the order of
the reboots does not matter for patches.

## Reboots: kured

kured runs on every node in `kube-system`. When it finds a marked node it:

1. takes a cluster-wide lock, so only one node reboots at a time
   (`concurrency: 1`);
2. cordons and drains the node, honouring PodDisruptionBudgets and Longhorn's
   drain policy;
3. reboots it into the new snapshot;
4. uncordons it once it is back and releases the lock.

It never forces a reboot when the drain fails (`forceReboot: false`). A drain
that never finishes, such as a PodDisruptionBudget nobody can satisfy, blocks
the reboot: the node keeps running the old snapshot until someone looks. kured
annotates the nodes it works on (`annotateNodes: true`), so
`kubectl describe node` shows what it is doing.

| Setting | Default | Why |
|---|---|---|
| `hkc_kured_enabled` | `true` | Off leaves reboots to you. See the note below |
| `hkc_kured_period` | `1h` | How often kured looks for marked nodes |
| `hkc_kured_start_time`, `hkc_kured_end_time` | `0:00`, `23:59` (UTC) | The reboot window |
| `hkc_kured_reboot_days` | `[]` (every day) | Days reboots may happen, for example `[sa, su]` |
| Chart and image | Chart 6.1.0, kured 1.23.0, checksum and digest pinned | Every download is pinned and verified |

**Set the window to your maintenance window.** The default allows reboots at
any time. How: [Setting the reboot window](how-to/set-the-reboot-window.md).

Applications stay up during a reboot only if they can: two or more replicas,
spread over nodes, with a PodDisruptionBudget. The VM test marks two nodes at
once, as an update would and checks that kured reboots both, never more than
one at a time, while an application with two replicas and a
PodDisruptionBudget answers through the ingress the whole time.

On a single node there is nowhere to move pods to, so a reboot takes
everything down for a few minutes; Longhorn's drain policy is relaxed there so
the reboot can happen at all.

Switching kured off later does not undo the node settings: `REBOOT_METHOD`
stays `kured` and `rebootmgr` stays off, so nothing reboots the nodes after
updates until you arrange it. Reset `REBOOT_METHOD` (for example to `auto` or
`rebootmgr`) yourself if you switch kured off.

## Minor upgrades of RKE2

A new minor version is your decision: set `hkc_rke2_minor` (a quoted string,
for example `"1.38"`) and run `site.yml`. **Change nothing else in the same
run**: an upgrade run should only upgrade. The servers re-apply their local
manifests when they boot into the new version, so other changes would land
in the middle of the upgrade.

| Step | What | Why |
|---|---|---|
| Check the step | The new minor version is exactly one above the installed one, never lower | Kubernetes supports one minor version at a time and no downgrades |
| Check it is published | A request for the new version's repository metadata at `rpm.rancher.io` | Done **before** the repository file changes: Leap Micro's nightly update installs whatever that file points at, so a refused or unpublished version must never get into it |
| Check Rancher | With Rancher on, the new version must be below `hkc_rancher_kube_below` | Rancher 2.16.0's chart refuses Kubernetes 1.38 |
| One node at a time, servers first | `site.yml` runs with `serial: 1`, servers before agents | RKE2's documented order: the control plane is never older than the kubelets |
| Check the other nodes | Every other node is Ready and not cordoned | Never two nodes out at once: not while another upgrade or a kured reboot has one cordoned and not while one is down |
| Mark and drain | The label `hkc/upgrade-cordoned=true`, then `kubectl drain --ignore-daemonsets --delete-emptydir-data`, up to `hkc_upgrade_drain_timeout` (15 minutes) | Pods move to other nodes and PodDisruptionBudgets are honoured. A drain that cannot finish stops the run instead of forcing it. Skipped on a single node |
| Install | `zypper update` of `rke2-common`, `rke2-selinux` and the server or agent package, in a new snapshot, with the same success check and retries as the first install | Packages from Rancher's signed repository; transactional-update's exit code cannot be trusted |
| Reboot, wait, check | Reboot into the snapshot; wait until RKE2 runs and the node is Ready; check the kubelet reports the new minor version | The node is only put back when it demonstrably runs the new version |
| Uncordon | `kubectl uncordon` and the label removed | The node takes pods again before the next one starts |

**If a run stops halfway**, the nodes already upgraded stay upgraded and the
rest still run the old version, which Kubernetes supports. Fix the cause and
run `site.yml` again: it continues with the nodes still on the old version. A
node that was drained but not put back carries the label
`hkc/upgrade-cordoned`; the next run finds it, waits until the node is Ready
and uncordons it.

Cilium, Traefik and the other charts RKE2 ships are upgraded with RKE2.

**Tested only as far as the repositories allow.** Rancher does not yet
publish packages for 1.38, so the path can be tried today from 1.36 to 1.37;
see the [testing guide](testing-guide.md#upgrade-rke2-by-one-minor-version).
Read [Upgrading RKE2](how-to/upgrade-rke2.md) before you upgrade a real
cluster.

## Chart upgrades

The charts HKC pins itself change when their version and checksum in the
defaults change, in a new HKC release or because you override them. Run
`site.yml`; RKE2's Helm controller upgrades the chart in place. HKC has no
separate upgrade logic for charts and chart upgrades have not been tested on
their own; read the chart's release notes first.
