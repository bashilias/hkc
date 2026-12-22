# What kured does and setting the reboot window

## What happens during a reboot

Leap Micro installs updates every day into a new snapshot. When an update
needs a reboot, transactional-update creates `/var/run/reboot-required`
instead of rebooting. kured, which runs on every node, looks for that file
every `hkc_kured_period` (default one hour). Inside the reboot window it:

1. takes a cluster-wide lock, so only one node reboots at a time;
2. cordons the node: no new pods land on it;
3. drains it: pods are evicted and start elsewhere, honouring
   PodDisruptionBudgets and Longhorn's drain policy;
4. reboots the node into the new snapshot;
5. once the node is back, uncordons it and releases the lock.

Then the next marked node gets its turn.

If the drain cannot finish, for example because a PodDisruptionBudget allows
no disruption or a volume's last healthy replica is on the node, kured does
**not** force the reboot. The node keeps running the old snapshot. Look at
`kubectl get nodes` (a node stuck in `SchedulingDisabled`), `kubectl describe
node <node>` and kured's log on that node:

```sh
kubectl -n kube-system logs ds/kured --tail=50    # or the kured pod on that node
```

## Keeping applications up

kured can only keep an application up if the application can survive one
node going away:

- run two or more replicas, spread over nodes (a topology spread constraint
  or pod anti-affinity);
- add a PodDisruptionBudget, for example `maxUnavailable: 1`;
- for volumes, keep Longhorn's replica count at 2 or more on a cluster with
  enough nodes.

This is exactly what the VM test checks: an application with two replicas and
a PodDisruptionBudget answers through the ingress the whole time two nodes
reboot one after the other.

## Setting the window

By default kured may reboot at any time, any day. Set your maintenance window
in the inventory, in **UTC**:

```yaml
hkc_kured_start_time: "2:00"
hkc_kured_end_time: "5:00"
hkc_kured_reboot_days: [sa, su]     # empty means every day
```

Run `site.yml` to apply it. The days use kured's day names; its own default
list is `su`, `mo`, `tu`, `we`, `th`, `fr`, `sa`.

`hkc_kured_period` sets how often kured looks. With a short window, keep the
period well below its length, or a check may fall just outside it. Each node
reboots in its own turn, so with many nodes a short window may not fit all of
them in one night; the rest follow the next night.

## Rebooting a node by hand

To let kured do it in the window, mark the node yourself:

```sh
sudo touch /var/run/reboot-required
```

To reboot right now instead, drain it first:

```sh
kubectl drain <node> --ignore-daemonsets --delete-emptydir-data
sudo systemctl reboot
# when it is back:
kubectl uncordon <node>
```

Don't reboot a second node before the first is back and Ready.
