# Upgrading RKE2

Patch releases (1.37.4 to 1.37.5) need nothing from you: they arrive with
Leap Micro's daily update and kured reboots the nodes one at a time. This
page is about a **minor** upgrade, for example 1.37 to 1.38. How the role
does it, step by step, is on [Updates and upgrades](../updates-and-upgrades.md#minor-upgrades-of-rke2).

> **Not yet done on a real cluster.** The upgrade path can only be tried
> today from 1.36 to 1.37, because Rancher does not yet publish RKE2 1.38
> packages. The role checks that the new version is published before it
> changes anything.

## Before you start

- **Read the release notes** of the new RKE2 and Kubernetes versions:
  removed APIs, changed defaults, Cilium and Traefik versions.
- **Check what HKC supports.** HKC's settings were researched against one
  minor version ([Versions](../versions.md)). A new minor version may change
  what the CIS profile sets or what kube-bench expects; run the audit
  afterwards.
- **Rancher on?** Rancher 2.16.0 refuses Kubernetes 1.38. With Rancher on,
  the role refuses `hkc_rke2_minor: "1.38"` until `hkc_rancher_kube_below` is
  raised together with a Rancher version that supports it.
- **Take an etcd snapshot** and make sure it is off the nodes:

  ```sh
  sudo rke2 etcd-snapshot save --name before-upgrade
  ```

- **Run the audit** and fix anything failing first, so you know what changed.
- **Every node must be Ready and none cordoned.** The role refuses to drain a
  node while another one is out, including during a kured reboot. Pause
  kured if a reboot is due: set the reboot window so it cannot overlap.
- **Make sure applications survive one node going away** (replicas,
  PodDisruptionBudgets), as for kured.

## Upgrade

Change **only** `hkc_rke2_minor`, to the next minor version, as a quoted
string:

```yaml
hkc_rke2_minor: "1.38"
```

Don't combine it with other changes in the same run: the servers re-apply
their local manifests when they boot into the new version.

Then run the playbook as usual:

```sh
ansible-playbook -i inventory.yml bashilias.hkc.site --ask-vault-pass
```

It works through the nodes one at a time, servers first: check the other
nodes are in service, mark and drain the node, install the new packages in a
new snapshot, reboot, wait until it is Ready and runs the new version,
uncordon. A single drain may take up to `hkc_upgrade_drain_timeout`
(15 minutes).

The role refuses:

- a step of more than one minor version, or a downgrade;
- a version Rancher's repository does not publish;
- with Rancher on, a version at or above `hkc_rancher_kube_below`;
- to drain a node while another node is cordoned or not Ready.

## Afterwards

```sh
kubectl get nodes -o wide        # every node on the new version, Ready
ansible-playbook -i inventory.yml bashilias.hkc.audit
```

The report's `versions` shows the RKE2 and Kubernetes versions each node ran.

## If it stops halfway

Nodes already upgraded stay upgraded; the rest still run the old version,
which Kubernetes supports for a while. Fix the cause (often a drain that
could not finish: look for a PodDisruptionBudget with no room, or Longhorn
holding a volume's last replica) and run the playbook again. It continues
with the nodes still on the old version. A node that was drained but never
put back carries the label `hkc/upgrade-cordoned`; the next run finds it and
uncordons it once it is Ready.

```sh
kubectl get nodes -l hkc/upgrade-cordoned
```

Don't downgrade: Kubernetes does not support it. If the new version is
unusable, restoring the etcd snapshot on reinstalled nodes of the old version
is the way back and that path has not been tested.
