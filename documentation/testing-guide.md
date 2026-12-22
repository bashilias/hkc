# Manual testing guide

This guide is for testing HKC by hand on real virtual machines, in a layout
close to production. The automated VM test (`tests/vm/run.sh`) runs the same
checks on small VMs; every command and expected result below is taken from
its scripts in `tests/vm/`, so when in doubt, the script is the reference.

Work through the steps in order: later steps assume the cluster from the
earlier ones. Note the result of each step; a failure is worth an issue with
the output attached.

## What has never run on a VM

These parts are built and reviewed but have **never run on a VM**. They need
the most attention:

| Feature | Step |
|---|---|
| Upgrading RKE2 to the next minor version | [Upgrade RKE2 by one minor version](#upgrade-rke2-by-one-minor-version) |
| Removing a node and adding one to a running cluster as a separate step | [Remove and add a node](#remove-and-add-a-node) |
| Webhooks answering from every server of a three-server cluster (Longhorn, policy-controller, Rancher) | [Webhooks from every server](#webhooks-from-every-server) |
| The supply chain end to end on a real cluster (allowlist, signatures, scanning together with your own registry) | [Supply chain](#supply-chain) |
| The framework mapping in the audit report, read by a person | [The audit](#the-audit) |
| Rancher, including Fleet's local agent | [Rancher](#rancher) |
| Restoring etcd from S3 and restoring onto a replacement server | [Restore the cluster from an etcd snapshot](#restore-the-cluster-from-an-etcd-snapshot) |
| Sign-in with a real identity provider such as Entra ID | [Sign-in with OIDC](#sign-in-with-oidc) |

## The test cluster

| | Count | vCPUs | Memory | Disk |
|---|---|---|---|---|
| Servers | 3 | 4 | 8 GB | 60 GB |
| Agents | 2 (1 is enough for most steps) | 4 | 8 GB | 60 GB |
| Helper machine (log receiver, S3, OIDC issuer) | 1 | 2 | 2 GB | 20 GB |

These sizes are a recommendation, not a measured minimum. The VM test gets
by with 4.5 GB and 2 CPUs per node; the first server needs the most memory,
because it carries every component alone until the others join.

All nodes:

- **openSUSE Leap Micro 6.2**, freshly installed, `kernel-default`.
- A named admin user (not root) with your SSH key and sudo, for example set
  up with Combustion.
- One network for cluster traffic (for example `192.168.76.0/24`), reachable
  between all nodes. Your workstation in an administration network.
- Internet access for packages, charts and images.
- No disk encryption needed for the test, but note it: the audit does not
  check it (`NODE-13` is yours).

On your workstation: Ansible (ansible-core 2.18 or newer), the collection
installed from your checkout, `kubectl`, `curl`, `jq`, `openssl`.

### Inventory

```yaml
all:
  children:
    hkc_servers:
      hosts:
        server1: {ansible_host: 192.168.76.11}
        server2: {ansible_host: 192.168.76.12}
        server3: {ansible_host: 192.168.76.13}
    hkc_agents:
      hosts:
        agent1: {ansible_host: 192.168.76.21}
        agent2: {ansible_host: 192.168.76.22}
  vars:
    ansible_user: hkc-admin
    hkc_admin_cidrs: ["192.168.1.0/24"]        # where your workstation is
    hkc_node_cidrs: ["192.168.76.0/24"]
    hkc_longhorn_crypto_key: "{{ vault_longhorn_key }}"   # openssl rand -base64 48
    # The test images come from Kubernetes' test registry, which redirects
    # downloads to Google's and Amazon's storage.
    hkc_image_registries_extra: ["registry.k8s.io/e2e-test-images/"]
    hkc_registry_fqdns_extra: ["registry.k8s.io", "*.registry.k8s.io", "*-docker.pkg.dev",
                               "prod-registry-k8s-io-*.s3.dualstack.*.amazonaws.com"]
    # For the reboot test: kured looks every minute instead of every hour.
    hkc_kured_period: 1m
```

Every test below that needs a pod uses this image, which the inventory above
admits:

```text
registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
```

Most commands run on the first server as root, with:

```sh
sudo -i
export KUBECONFIG=/etc/rancher/rke2/rke2.yaml PATH=$PATH:/var/lib/rancher/rke2/bin
```

## First run and second run

```sh
export ANSIBLE_TIMEOUT=30
ansible-playbook -i inventory.yml bashilias.hkc.site --ask-vault-pass
```

**Expect:** the run finishes without failures. The nodes go one at a time:
server1, server2, server3, then the agents; each reboots once.

```sh
kubectl get nodes -o wide
```

**Expect:** five nodes, all `Ready`, all on RKE2 1.37.x.

Run the playbook a second time.

**Expect:** `changed=0` for every node in the recap. Anything changed on a
second run is a bug.

### The role refuses a broken node

On one node, `sudo setenforce 0`, then run the playbook.
**Expect:** it stops with `SELinux is Permissive; HKC requires Enforcing`.
Run the audit too (next step): **expect** `selinux-enforcing` to fail. Then
`sudo setenforce 1`.

## The audit

```sh
ansible-playbook -i inventory.yml bashilias.hkc.audit
ls hkc-audit/
```

**Expect:** the playbook passes and writes `hkc-audit/<node>.json` for all
five nodes. A quick summary per node:

```sh
for f in hkc-audit/*.json; do
  jq -r '"--- \(.node): \(.result)",
         (.checks[] | "\(.result | ascii_upcase) \(.name) [\(.controls | join(","))]"),
         "kube-bench \(.kube_bench.benchmark): \(.kube_bench.pass) pass, \(.kube_bench.fail) fail; unexplained: \(.kube_bench.unexplained)"' "$f"
done
```

**Expect:**

- `result` is `pass` on every node, no check `FAIL`.
- `OPERATOR` for `oidc-sign-in`, `mfa-at-sign-in`, `etcd-snapshots-off-node`,
  `volume-backups-scheduled`, `log-sender-running` and `image-signatures`
  (nothing configured yet). `servers-survive-one-loss` passes with three
  servers.
- kube-bench `unexplained` is empty; `excepted` lists only the published
  exceptions ([The audit](the-audit.md#kube-bench-exceptions)).
- Servers have many more checks than agents.
- `versions` names RKE2, Kubernetes, Leap Micro 6.2 and the kernel.

**The framework mapping (never reviewed by a person):** read `frameworks` in
one server's report and a few checks' `frameworks`. Does every NIS2, CIS,
BSI and ISO reference make sense for that check? Compare with the
[compliance pages](compliance/README.md). Note anything that looks wrong.

### From outside

From your workstation:

```sh
curl -sk -o /dev/null -w '%{http_code}\n' https://192.168.76.11:6443/version   # expect 401
curl -sk --max-time 10 https://192.168.76.11:10250/healthz; echo "exit $?"      # expect a timeout: the kubelet is dropped
curl -sk -o /dev/null -w '%{http_code}\n' https://192.168.76.11/               # expect 404: Traefik, no route yet
curl -sk --tls-max 1.1 https://192.168.76.11/; echo "exit $?"                  # expect a failure: no TLS 1.1
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://192.168.76.11/ # expect 301 or 308 to https://
ssh root@192.168.76.11 true                                                     # expect: refused
```

From a machine **outside** `hkc_admin_cidrs`, SSH and port 6443 should time
out.

## Network rules

Create two namespaces, a server in each and a client in the first (the pod
spec is the one in `tests/vm/network.sh`: non-root, read-only root, requests
and limits):

```sh
for ns in hkc-net-a hkc-net-b; do kubectl create namespace $ns; done
for ns in hkc-net-a hkc-net-b; do
kubectl apply -f - <<YAML
apiVersion: v1
kind: Pod
metadata: {name: server, namespace: $ns, labels: {app: server}}
spec:
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: registry.k8s.io/e2e-test-images/agnhost:2.68.0@sha256:bca0907778bb7505ffc553c3cc7ff58d0d532ba5529797546e080e931b25d062
      args: [netexec, --http-port=8080]
      securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
      resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: server, namespace: $ns}
spec: {selector: {app: server}, ports: [{port: 8080}]}
YAML
done
# the client: the same pod, named client, with args [pause], in hkc-net-a
```

Then, with `connect() { kubectl -n hkc-net-a exec client -- /agnhost connect --timeout=5s "$1"; }`:

| Test | Command | Expect |
|---|---|---|
| Default deny, same namespace | `connect <server-a-pod-ip>:8080` | Fails |
| Default deny, other namespace | `connect <server-b-pod-ip>:8080` | Fails |
| A policy opens a namespace | Apply `allow-within-namespace` from [Network traffic](network-traffic.md#traffic-within-one-namespace) in `hkc-net-a`, wait 5 s, `connect server.hkc-net-a.svc.cluster.local:8080` | Connects (so DNS works too) |
| Other namespace stays closed | `connect <server-b-pod-ip>:8080` | Fails |
| Metadata rule accepted | `kubectl get ciliumclusterwidenetworkpolicy hkc-deny-metadata -o jsonpath='{.status.conditions[?(@.type=="Valid")].status}'` | `True` |
| Metadata blocked (on a cloud VM with a metadata service) | `connect 169.254.169.254:80` | Fails; Tetragon records it (see below) |
| NodePort refused | `kubectl -n hkc-net-a create service nodeport t --tcp=8080 --dry-run=server` | Refused, message starts with `HKC:` |
| NodePort with the label | `kubectl label namespace hkc-net-a hkc-allow-service-exposure=true`, then the same command | Accepted |

**kube-system has no internet.** Create the same pod (with `args: [pause]`)
as `hkc-egress-test` in `kube-system` and check first that the node itself
reaches `https://rpm.rancher.io`:

| Command | Expect |
|---|---|
| `kubectl -n kube-system exec hkc-egress-test -- /agnhost connect --timeout=5s kubernetes.default.svc.cluster.local:443` | Connects |
| `kubectl -n kube-system exec hkc-egress-test -- /agnhost connect --timeout=5s rpm.rancher.io:443` | Fails with a timeout, **not** with a DNS error (so CoreDNS still resolves outside names) |

Clean up: `kubectl delete namespace hkc-net-a hkc-net-b; kubectl -n kube-system delete pod hkc-egress-test`.

## Workload rules and the sample application

Each line is a server-side dry run of the compliant pod from
`tests/vm/workloads.sh` with one property removed:

| Test | Expect |
|---|---|
| The compliant pod in a new namespace | Allowed |
| Without `readOnlyRootFilesystem: true` | Refused, `HKC:` … `WL-3` |
| With `runAsGroup: 0` | Refused (`WL-3`) |
| Without resource requests and limits | Refused (`WL-4`) |
| The compliant pod in `default` | Refused (`WL-5`) |
| On the default service account with `automountServiceAccountToken: true` | Refused (`IAM-6`) |
| A new namespace: `kubectl get sa default -n <ns> -o jsonpath='{.automountServiceAccountToken}'` | `false` |
| `kubectl label namespace <ns> pod-security.kubernetes.io/enforce=privileged --dry-run=server` | Refused (`WL-1`) |
| A privileged pod in a new namespace named `tigera-operator` | Refused: `violates PodSecurity` |
| `kubectl label namespace <ns> hkc-workload-exception=true`, then the pod without a read-only root | Allowed |
| A Secret of type `kubernetes.io/service-account-token` | Refused (`IAM-7`) |

**The sample application:** deploy the example from
[Deploying workloads](deploying-workloads.md#a-complete-example), with a host
name you can resolve to a node and a self-signed certificate in `app-tls`.

| Check | Expect |
|---|---|
| `kubectl -n hkc-sample rollout status deployment/app` | Rolls out, without an exception label on the namespace |
| `kubectl -n hkc-sample exec deploy/app -- sh -c 'echo hkc > /data/probe && cat /data/probe'` | `hkc` |
| On the node running the pod: `cryptsetup status <pv-name>` (the PVC's `spec.volumeName`) | `type: LUKS2` |
| From your workstation: `curl -sk --resolve app.example.com:443:<node-ip> https://app.example.com/hostname` | The pod's name, `app-…` |

Leave it running: later steps use it.

## Secrets encryption

On the first server (from `tests/vm/secrets.sh`):

```sh
kubectl -n default create secret generic hkc-secret-test --from-literal=v=hkc-test-12345
etcd_pod=$(kubectl -n kube-system get pods -l component=etcd -o name | head -n 1)
tls=/var/lib/rancher/rke2/server/tls/etcd
kubectl -n kube-system exec "$etcd_pod" -- etcdctl --cacert $tls/server-ca.crt \
  --cert $tls/server-client.crt --key $tls/server-client.key \
  get /registry/secrets/default/hkc-secret-test --print-value-only | head -c 60 | tr -c '[:print:]' '.'
```

**Expect:** the value starts with `k8s:enc:secretbox:v1:` and the plain text
`hkc-test-12345` is nowhere in it.

```sh
rke2 secrets-encrypt rotate-keys
rke2 secrets-encrypt status      # repeat until it shows reencrypt_finished
```

**Expect:** the same etcdctl command shows a different key name after the
prefix and `kubectl -n default get secret hkc-secret-test -o jsonpath='{.data.v}' | base64 -d`
still prints `hkc-test-12345`. Delete the Secret afterwards.

## Runtime detection (Tetragon)

Create a test namespace and pod as in `tests/vm/tetragon.sh`: its own service
account, `supplementalGroups: [42]` (so it may read `/etc/shadow`), the
agnhost image with `args: [pause]`. Then:

```sh
x() { kubectl -n hkc-tetragon exec probe -- "$@"; }
x /bin/bash -c 'true hkc-shell-test'
x cat /var/run/secrets/kubernetes.io/serviceaccount/token
x cat /etc/shadow
x /agnhost connect --timeout=3s 169.254.169.254:80
x socat -u OPEN:/dev/null,setuid-early=0 STDOUT
x setpriv --inh-caps=+net_raw true
```

On the node running the pod, look in `/var/log/tetragon/tetragon.log` for
events in namespace `hkc-tetragon` (see
[Reading Tetragon events](how-to/read-tetragon-events.md)). **Expect:**

| Event | How to recognise it |
|---|---|
| The shell | `process_exec` with binary `/bin/bash` and `hkc-shell-test` in its arguments, `process_credentials.uid` 65534 |
| Token read | `process_kprobe`, `policy_name` `hkc-sensitive-files`, path containing `kubernetes.io/serviceaccount/` |
| Shadow read | Same policy, path `/etc/shadow` |
| Metadata connection | `hkc-metadata-access`, `daddr` `169.254.169.254` |
| `setuid(0)` | `hkc-privilege-change`, a `function_name` containing `setuid` |
| Capability change | `hkc-privilege-change`, `function_name` `security_capset` |

The audit's `tetragon-rules-loaded` must pass on every server.

## Logging to a receiver

On the helper machine, run a TLS syslog receiver. The test's own receiver
works: make a key and certificate for the helper's address in a folder, then

```sh
python3 -I tests/vm/log_receiver.py syslog <folder> 6514
```

It appends every message to `<folder>/received`. Set in the inventory:

```yaml
hkc_log_destination:
  type: syslog
  host: 192.168.76.30          # the helper
  port: 6514
  cidrs: ["192.168.76.30/32"]
  ca: "{{ lookup('file', '<folder>/tls.crt') }}"
```

Run the playbook twice. **Expect:** the second run changes nothing; the audit
passes with `log-sender-running` now a pass.

Then cause one event of each kind (from `tests/vm/logging.sh`) and find it in
`received`:

| Cause | Find |
|---|---|
| `kubectl -n default create configmap hkc-log-audit-1; kubectl -n default delete configmap hkc-log-audit-1` | `hkc-log-audit-1` (API audit log) |
| `logger -t hkc-log-probe hkc-log-journal-1` on a node | `hkc-log-journal-1` (journal) |
| Any Tetragon event, as above | App name `tetragon` |
| Any pod writing to its log | App name `container` |

**An outage:** stop the receiver, wait 20 seconds, cause events, wait 20
seconds. On a node, `find /var/lib/hkc/fluent-bit/buffer -type f -name '*.flb' | wc -l`
is above 0. Start the receiver again: **expect** the events to arrive.

**OpenTelemetry:** start the receiver with `otlp` instead of `syslog`, set
`type: otlp`, the port and `headers: {Authorization: "Bearer test"}`, run
the playbook. **Expect:** lines `POST /v1/logs Bearer test` in `received`,
and an audit event among them.

**Switching off:** remove `hkc_log_destination` and run the playbook.
**Expect:** the namespace `hkc-logging` is gone; `/var/lib/hkc/fluent-bit`
stays on the nodes.

## Supply chain

Server-side dry runs of a compliant pod with different images (from
`tests/vm/supply-chain.sh`), in a new namespace `hkc-sc`:

| Image | Expect |
|---|---|
| The agnhost image (listed) | Allowed |
| `quay.io/hkc-test/unlisted:1.0` | Refused: `HKC: images must come from an approved registry (SC-1)` |
| `busybox:1.37` | Refused, naming `docker.io/library/busybox` |
| `docker.io/longhornio-test/longhorn-manager:v1` | Refused (look-alike of `docker.io/longhornio/`) |
| Listed main container, unlisted init container | Refused |
| A running listed pod, then `kubectl -n hkc-sc set image pod/<pod> c=quay.io/hkc-test/unlisted:1.0 --dry-run=server` | Refused |
| A debug container with an unlisted image (`kubectl debug`) | Refused |

**Signatures.** Add a policy for policy-controller's own release identity
(the one the VM test uses) and run the playbook:

```yaml
hkc_image_signature_policies:
  - name: hkc-test
    spec:
      images:
        - glob: "ghcr.io/sigstore/policy-controller/**"
        - glob: "registry.k8s.io/e2e-test-images/**"
      authorities:
        - keyless:
            url: https://fulcio.sigstore.dev
            identities:
              - issuer: https://token.actions.githubusercontent.com
                subjectRegExp: "^https://github[.]com/sigstore/policy-controller/[.]github/workflows/release[.]yaml@refs/tags/v.*$"
```

Create `hkc-sigs` and label it `policy.sigstore.dev/include=true`.

| Image, namespace | Expect |
|---|---|
| `ghcr.io/sigstore/policy-controller/policy-controller@sha256:0bcd60beb93f4427c29cf3a669743caf58490e98ded4380c33c09f092734a6ab` in `hkc-sigs` | Allowed (it may take a minute until the policy is picked up) |
| The agnhost image in `hkc-sigs` | Refused: no matching signatures |
| The agnhost image in `hkc-sc` (unlabelled) | Allowed |

Then try **your own** registry and a signed image of your own: add the
registry to `hkc_image_registries_extra` and its hosts to
`hkc_registry_fqdns_extra`, write a policy for your signing identity and
check an unsigned image of yours is refused while a signed one is admitted.
This end-to-end path has not been tried.

**Scanning.** Within about 15 minutes:

```sh
kubectl -n hkc-sample get vulnerabilityreports
```

**Expect** at least one report; the audit's `vulnerabilities` section on the
servers counts the findings for `hkc-sample`.

## Webhooks from every server

New, never run on a VM. In a three-server cluster the API server on any
server must reach the admission webhooks of Longhorn and policy-controller
(and Rancher's, when on), whichever node their pods run on. On each server,
the admin kubeconfig talks to that server's own API server
(`https://127.0.0.1:6443`), so run these on **each** of the three servers in
turn:

```sh
# Longhorn's validating webhook: a server-side dry run of a setting update
kubectl -n longhorn-system patch settings.longhorn.io upgrade-checker \
  --type merge -p '{"value":"false"}' --dry-run=server
# policy-controller's webhook: a dry run of a pod in the labelled namespace
# hkc-sigs (from the supply chain step), with the signed image from there
```

**Expect:** no `failed calling webhook`, `context deadline exceeded` or
`connection refused` errors, from every server. Real volumes exercise
Longhorn's webhook too: create a few PVCs and pods and check they all bind.
A webhook error that appears only from some servers is exactly what this
decision fixed. That a dry-run setting update reaches Longhorn's webhook is
an assumption; if it shows nothing either way, rely on the PVCs.

## Backup and restore of a volume

Run a small S3 server on the helper (for example MinIO, or the test's
`tests/vm/s3.sh <dir> <port> <access> <secret>`, which serves over HTTPS with
a self-signed certificate and creates the bucket `hkc-backups`). Set
`hkc_longhorn_backup` with `target: "s3://hkc-backups@us-east-1/"`, the
endpoint, keys, `cidrs` and `endpoint_ca` and run the playbook.

| Check | Expect |
|---|---|
| `kubectl -n longhorn-system get backuptargets.longhorn.io default -o jsonpath='{.status.available}'` | `true` (within a few minutes) |
| The audit | `volume-backups-scheduled` passes |
| Create the `VolumeSnapshotClass` and a `VolumeSnapshot` of `hkc-sample/data` ([Backup and restore](backup-and-restore.md#restoring-a-volume)) | `readyToUse: true` within 10 minutes |
| A new PVC from that snapshot, mounted in a pod; `cat /data/probe` | `hkc` |

## Restore the cluster from an etcd snapshot

Follow [Backup and restore](backup-and-restore.md#restoring-the-cluster-from-a-snapshot)
with three servers. Before, on the first server:

```sh
kubectl -n default create configmap hkc-dr-before --from-literal=at=before
rke2 etcd-snapshot save --name hkc-dr
kubectl -n default create configmap hkc-dr-after --from-literal=at=after
```

Then stop servers 2 and 3, reset on server 1 with the `hkc-dr-*` snapshot
from `/var/lib/rancher/rke2/server/db/snapshots/`, start server 1, remove
`/var/lib/rancher/rke2/server/db` on servers 2 and 3 and start them and
restart Longhorn's manager.

**Expect:** all nodes `Ready`; `hkc-dr-before` exists and `hkc-dr-after` does
not; the sample app still reads `hkc` from `/data/probe`; the audit passes.

Not yet tried: the same with `hkc_etcd_s3` set and the snapshot taken from
S3 and a restore onto a freshly installed replacement server (needs
`hkc_rke2_token`).

## Reboots by kured

Deploy the reboot application from `tests/vm/reboot-app.sh`: two replicas
with required anti-affinity across nodes, a PodDisruptionBudget, a Service,
an ingress NetworkPolicy and an Ingress. From your workstation, probe it
every two seconds:

```sh
while true; do curl -sk -o /dev/null -w '%{http_code}\n' --max-time 3 \
  --resolve reboot.example.com:443:<node-ip> https://reboot.example.com/hostname; sleep 2; done
```

Mark two nodes at once, as an update would (the last agent and server 2):

```sh
ssh agent2 sudo touch /var/run/reboot-required
ssh server2 sudo touch /var/run/reboot-required
```

**Expect** (with `hkc_kured_period: 1m`): within minutes both reboot (their
`/proc/sys/kernel/random/boot_id` changes), **never two cordoned at once**
(`watch kubectl get nodes`), both come back `Ready` and uncordoned and the
probe prints only `200`.

Then set a reboot window that is closed now
([how-to](how-to/set-the-reboot-window.md)), mark a node and check that it
waits for the window.

## Upgrade RKE2 by one minor version

Never run on a VM. Rancher publishes RKE2 packages for 1.36 and 1.37 but not
yet 1.38, so test **1.36 to 1.37** on a separate, fresh cluster:

1. Build it with `hkc_rke2_minor: "1.36"`. HKC's settings were researched
   against 1.37; whether everything works on 1.36 is part of the test.
2. Deploy the reboot application and start the probe, as above.
3. Take a snapshot, run the audit.
4. Set `hkc_rke2_minor: "1.37"` (change nothing else) and run the playbook.

**Expect:**

- The nodes upgrade one at a time, servers first; before each drain, the
  role checks that every other node is Ready and not cordoned.
- During a node's upgrade it carries the label `hkc/upgrade-cordoned=true`
  (`kubectl get nodes -l hkc/upgrade-cordoned`); afterwards the label is gone.
- `kubectl get nodes` ends with every node on v1.37.x; the probe stays at
  `200`.
- The audit passes afterwards.

Also try the refusals:

| Try | Expect |
|---|---|
| `hkc_rke2_minor: 1.37` (unquoted) | Refused: set a quoted minor version |
| A jump of two minor versions, or a downgrade | Refused before anything changes |
| A version not yet published (for example `"1.38"` today) | Refused after the repository check; the repository file on the nodes is unchanged |
| Cordon one node by hand, then start the upgrade | Refused: another node is not in service |
| Stop the run after a node was drained (Ctrl-C), then run again | The next run finds the label and uncordons the node |

## Remove and add a node

Never run on a VM.

```sh
ansible-playbook -i inventory.yml bashilias.hkc.remove_node -e hkc_remove_node=agent2
```

**Expect:** the node is drained, RKE2 stopped and disabled, the node deleted
from Kubernetes, `rke2-killall.sh` run on it. Check
`kubectl -n longhorn-system get nodes.longhorn.io`: does Longhorn still list
the node? (Not known; note what you see.)

Remove **server3** the same way. **Expect:** refused, because two servers
would remain. Then add a fourth server (server4) to the inventory, run
`site.yml` and remove server3:

**Expect:** after removal, three servers; on server1,
`kubectl -n kube-system exec <etcd-pod> -- etcdctl ... member list` (with the
certificates from the secrets step) shows three members, not four.

Try `remove_node` with `hkc_remove_node=server1`: **expect** a refusal.
Try `hkc_remove_node_unreachable=true` without `hkc_remove_node_name`:
**expect** a refusal asking for the name.

**Add the node back:** reinstall agent2, add it to the inventory, run
`site.yml`. **Expect:** the other nodes report no changes, agent2 joins and is
`Ready`, the audit passes.

## Rancher

Never run on a cluster. Set `hkc_rancher_enabled: true`, a host name that
resolves to your nodes, a certificate for it in `hkc_rancher_tls` and a
bootstrap password ([Rancher](rancher.md)). Run the playbook.

| Check | Expect |
|---|---|
| The run | Waits for Rancher and its webhook and passes |
| `kubectl -n cattle-system get pods`, `kubectl get pods -A | grep -E 'cattle|fleet'` | All running; nothing refused (`kubectl get events -A | grep HKC`) |
| The audit | All `rancher-*` checks pass, except `rancher-sign-in` (`operator`) |
| From the administration network: `https://<hostname>/` | Rancher's login page, with your certificate |
| From outside `hkc_rancher_source_cidrs` | Refused |
| Sign in as `admin` with the bootstrap password | Works. Does Rancher force a new password? Note it |
| **Fleet's local agent** | `kubectl -n cattle-fleet-local-system get pods` runs and in Rancher's UI the local cluster shows in Continuous Delivery as ready. A Secret of type `kubernetes.io/service-account-token` in `fleet-local` or `cluster-fleet-local-*` was admitted |
| A long-lived token Secret in any other ordinary namespace | Still refused (`IAM-7`) |
| `kubectl -n cattle-system logs deploy/rancher -c rancher-audit-log` | Audit lines for your sign-in |
| `ausearch -m AVC -ts recent` on the nodes | No denials for Rancher's pods |
| Webhooks from every server | As in [Webhooks from every server](#webhooks-from-every-server), with a change Rancher's webhook validates |
| `hkc_rke2_minor: "1.38"` with Rancher on | Refused: below `hkc_rancher_kube_below` |

Also note: whether Traefik sees the client's real address (the allowlist
depends on it), how noisy Rancher's log is about the blocked metadata
download, whether the Cluster API controller's image comes from Docker Hub
(it must, to pass the registry allowlist) and the kube-bench result with
Rancher on.

## Sign-in with OIDC

The VM test uses its own small issuer (`tests/vm/oidc_issuer.py`): `setup`
creates keys, a certificate and discovery files; `serve` serves them; `token`
prints a signed ID token. With it, or with your real provider, set
`hkc_oidc_issuer_url`, `hkc_oidc_client_id` (the test uses `hkc-test`) and,
for a private CA, `hkc_oidc_certificate_authority` and run the playbook.

```sh
curl -sk -X POST -H "Authorization: Bearer <token>" -H 'Content-Type: application/json' \
  -d '{"apiVersion":"authentication.k8s.io/v1","kind":"SelfSubjectReview"}' \
  https://<server>:6443/apis/authentication.k8s.io/v1/selfsubjectreviews
```

| Token | Expect |
|---|---|
| Valid, for the client ID | HTTP 201; `username` is `oidc:<user>`, groups carry `oidc:` |
| Signed with another key | HTTP 401 |
| For another audience | HTTP 401 |

With a real Entra tenant, follow
[Signing in with Microsoft Entra ID](how-to/sign-in-with-entra-id.md) and note
everything that differs from the guide, especially the user name claim and
the groups overage. The audit's `oidc-sign-in` passes once OIDC is set.

## Optional: Kubernetes conformance

Not automated. If you have one to two hours, running the Kubernetes
conformance tests (for example with hydrophone) shows which upstream tests
the hardening breaks. Every failure needs a reason; note them in an issue.
