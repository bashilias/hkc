# Finding logs

Where each log lives on an HKC cluster and how to read it. With a log
destination set, all of these except the role's own Ansible output also go to
your receiver ([Logging](../logging.md)).

## On a node

As root (`sudo -i`), on the node in question:

| What | Where | How to read it |
|---|---|---|
| RKE2 itself (start-up, joining, etcd, certificates) | The journal | `journalctl -u rke2-server` on servers, `journalctl -u rke2-agent` on agents |
| The API server's audit log (servers) | `/var/lib/rancher/rke2/server/logs/audit.log`, plus rotated files next to it | `tail -f`, or `jq` for JSON |
| Container logs, all pods on this node | `/var/log/pods/<namespace>_<pod>_<uid>/<container>/` | Prefer `kubectl logs`; these files are what the log sender reads |
| Control-plane components (servers) | Static pods in `kube-system`: `kube-apiserver-<node>`, `etcd-<node>` and so on | `kubectl -n kube-system logs kube-apiserver-<node>` |
| Tetragon's events | `/var/log/tetragon/tetragon.log` | See [Reading Tetragon events](read-tetragon-events.md) |
| SELinux denials | auditd's log, `/var/log/audit/audit.log` | `ausearch -m AVC -ts recent`, or `grep denied /var/log/audit/audit.log` |
| Updates and snapshots | The journal and transactional-update's log | `journalctl -u transactional-update`, `/var/log/transactional-update.log`, `snapper list` |
| kured's reboots | kured's pod on the node | `kubectl -n kube-system logs ds/kured` (or the pod on that node) |
| SSH logins | The journal | `journalctl -u sshd` |
| The log sender's own state | Fluent Bit's pod | `kubectl -n hkc-logging logs ds/fluent-bit` |

On servers, `kubectl` is at `/var/lib/rancher/rke2/bin/kubectl` and the admin
kubeconfig at `/etc/rancher/rke2/rke2.yaml`:

```sh
export KUBECONFIG=/etc/rancher/rke2/rke2.yaml PATH=$PATH:/var/lib/rancher/rke2/bin
```

## In the cluster

| What | Command |
|---|---|
| A pod's log | `kubectl -n <ns> logs <pod> [-c <container>]` |
| A crashed container's previous run | `kubectl -n <ns> logs <pod> --previous` |
| Events: refused pods, failed pulls, failed probes | `kubectl -n <ns> get events --sort-by=.lastTimestamp` |
| Why an object was refused by an admission rule | The error `kubectl apply` prints; for a Deployment, the ReplicaSet's events: `kubectl -n <ns> describe rs` |
| A chart RKE2 installs (Longhorn, Tetragon, kured...) | The Helm job in `kube-system`: `kubectl -n kube-system get jobs`, then `kubectl -n kube-system logs job/helm-install-<name>` |
| Longhorn | `kubectl -n longhorn-system logs ds/longhorn-manager` |
| policy-controller | `kubectl -n cosign-system logs deploy/policy-controller-webhook` |
| Trivy Operator | `kubectl -n trivy-system logs deploy/trivy-operator` |
| Rancher (when on) | `kubectl -n cattle-system logs deploy/rancher -c rancher`; its audit log is in the `rancher-audit-log` container |

## From Ansible

The playbook prints each task. A failed run shows the failing task's output;
run again with `-v` for more. The audit writes its reports to `hkc-audit/`
in the folder you run it from.
