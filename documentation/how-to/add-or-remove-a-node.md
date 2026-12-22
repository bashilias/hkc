# Adding or removing a node

## Adding a node

1. Install Leap Micro 6.2 on the new machine, with the same admin user and
   SSH key as the other nodes.
2. Make sure its address is inside `hkc_node_cidrs`, or add its network.
3. Add it to the inventory, in `hkc_servers` or `hkc_agents`. Add servers so
   the number stays **odd** (three, five).
4. Run the playbook as usual:

   ```sh
   ansible-playbook -i inventory.yml bashilias.hkc.site --ask-vault-pass
   ```

The existing nodes report no changes; the new one joins through the first
server. Then run the audit.

> Adding a node to a cluster that already runs has not been tested as a
> separate step. The VM test builds three servers and an agent in one run,
> which joins nodes the same way.

## Removing a node

Use the `remove_node` playbook, with the node's **inventory name**:

```sh
ansible-playbook -i inventory.yml bashilias.hkc.remove_node -e hkc_remove_node=agent1
```

It runs on the first server and:

1. refuses to remove the first server (every node joins through it);
2. refuses to leave fewer than three servers, or an even number, unless
   `hkc_single_server_ok: true` (etcd needs an odd majority to survive the
   loss of one);
3. drains the node, honouring PodDisruptionBudgets and Longhorn's drain
   policy, for up to `hkc_upgrade_drain_timeout`;
4. stops and disables RKE2 on the node;
5. deletes the node from Kubernetes; for a server, RKE2 also removes its etcd
   member;
6. runs `rke2-killall.sh` on the node, because stopping the service leaves
   its containers running.

Afterwards: remove the machine from the inventory and from `hkc_node_cidrs`
if it had a network of its own there. **Reinstall the machine before it joins
any cluster again**: its disk still holds the cluster's data and
certificates.

> Node removal has never run on a VM. That RKE2 removes a server's etcd
> member when its node object is deleted and what happens to Longhorn's own
> record of the node, are to be checked in the [testing guide](../testing-guide.md#remove-and-add-a-node).

### A machine that is already gone

If the machine is dead or unreachable, it cannot be drained or asked for its
name. Tell the playbook and give the node's name as Kubernetes knows it
(`kubectl get nodes`):

```sh
ansible-playbook -i inventory.yml bashilias.hkc.remove_node \
  -e hkc_remove_node=server3 \
  -e hkc_remove_node_unreachable=true \
  -e hkc_remove_node_name=hkc-server3
```

The drain, the stop and the clean-up on the node are skipped; the node is
deleted from Kubernetes.

### Retiring the first server

The first server in the inventory is the one every node joins through, so the
playbook will not remove it. To retire it: move another server to the top of
`hkc_servers`, run `site.yml` (every node now points at the new first server),
then remove the old one with `remove_node`. This has not been tested.
