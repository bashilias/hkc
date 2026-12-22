# Cluster layout: servers, agents and joining

## Servers and agents

Your inventory has two groups:

- **`hkc_servers`** run the control plane and etcd (and workloads too).
  Use one for a test, or an odd number from three for anything that matters.
- **`hkc_agents`** run only workloads. Zero or more.

```yaml
all:
  children:
    hkc_servers:
      hosts:
        server1: {ansible_host: 192.0.2.11}
        server2: {ansible_host: 192.0.2.12}
        server3: {ansible_host: 192.0.2.13}
    hkc_agents:
      hosts:
        agent1: {ansible_host: 192.0.2.21}
```

The **first server** in the inventory is special: it starts the cluster and
every other node joins through it.

## Why three servers

etcd needs a majority of its members to work. With three servers the cluster
survives the loss of one; with one, losing it stops the cluster. An even
number tolerates no more failures than one fewer, so two servers are worse
than one: either failing stops etcd.

The audit's `servers-survive-one-loss` (`DR-6`) fails with fewer than three
servers or an even number. If you accept a small cluster, for a test or a lab,
set `hkc_single_server_ok: true`: the audit then reports it as your choice
(`operator`) instead of failing.

## How nodes join

`site.yml` runs on one node at a time (`serial: 1`), in inventory order: the
first server, the other servers, then the agents. A node is finished and Ready
before the next one starts, so a failure stops at one node.

| Setting | What it does | Why |
|---|---|---|
| `hkc_rke2_token` | The cluster's join token, from your vault. Empty by default: the first server makes one and the role reads it from there (without logging it) and hands it to the other nodes in memory | Nothing secret in the repository or on the control machine's disk. Setting it lets you rebuild the first server with the same token, which a restore on a new server needs |
| `hkc_rke2_server_address` | Where joining nodes reach the first server, without scheme or port. Default: the first server's `hkc_rke2_node_ip`, else its `ansible_host` | Set it to a load balancer in front of all servers if you have one |
| `hkc_rke2_node_ip` | The address a node uses for cluster traffic. Empty: RKE2 picks the interface with the default route | Set it per host when nodes have a separate network for cluster traffic |
| `hkc_node_cidrs` | The networks the nodes reach each other on. **Required with more than one node** | A joining node is not yet known to Cilium, so the host firewall must let it reach the join port, the API, the kubelet, etcd, Cilium's health checks, VXLAN and WireGuard. Once a node has joined, Cilium knows it anyway |

On joining nodes `/etc/rancher/rke2/config.yaml` holds the token, which is
why that file is readable by root only.

## Sizing

What the VM test uses and what has worked:

| Layout | Memory and CPUs per node |
|---|---|
| One node (all components) | 6 GB, 4 CPUs |
| Several nodes | 4.5 GB, 2 CPUs |

These are test sizes, not production advice. The first server needs the most
memory: it starts the cluster and pulls every image first. A first
recommendation for a production-like test cluster is in the
[testing guide](testing-guide.md#the-test-cluster).

## Adding and removing nodes

In short: add a machine to the inventory and run `site.yml`; remove one with
the `remove_node` playbook. The steps and what the playbook refuses to do,
are in [Adding or removing a node](how-to/add-or-remove-a-node.md).
