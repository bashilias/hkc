# What HKC is built from and why

One rule guided every choice: *simple, secure, easy to maintain*. When two
options meet a requirement, HKC takes the one with fewer components and less
code of its own. A component nobody runs cannot be misconfigured and a check
HKC does not write is a check it does not have to maintain.

| Layer | Choice | Why, in one line |
|---|---|---|
| Node OS | openSUSE Leap Micro 6.2 (SLE Micro accepted) | Read-only system with transactional updates and rollback |
| Kubernetes | RKE2, with its CIS profile | Built to pass the CIS benchmark; ships an SELinux policy |
| Network | Cilium | Default-deny policies, WireGuard between nodes and a host firewall in one tool |
| Ingress | Traefik, as RKE2 ships it | Already part of RKE2, so it is patched with RKE2 |
| Storage | Longhorn | Replicated, encrypted volumes on the nodes' own disks |
| Workload policy | Pod Security `restricted` plus Kubernetes' built-in admission policies | No extra policy engine to run and patch |
| Runtime detection | Tetragon | eBPF, from Cilium's makers; sees processes, files and connections on every node |
| Log shipping | Fluent Bit | Small, buffers on disk, speaks syslog over TLS and OpenTelemetry |
| Reboots | kured | Reboots one node at a time after updates, draining it first |
| Image signatures | Sigstore policy-controller | Checks signatures and nothing else |
| Vulnerability scanning | Trivy Operator | Scans running images; results in the audit report |
| Sign-in | OIDC, through your identity provider | People sign in with accounts you can revoke |
| Audit | HKC's own checks plus kube-bench | The CIS benchmark auditors know, plus what it does not cover |
| Management UI (optional) | Rancher, off by default | For teams that want a UI; a large component, so only on request |
| Delivery | An Ansible collection | Runs from outside the cluster; most operations teams know it |

The exact versions are on the [versions page](versions.md).

## openSUSE Leap Micro

Leap Micro is a small operating system built to run containers. Its system
partition is **read-only**. Updates go into a new snapshot with
`transactional-update` and become active at the next reboot; a bad update can
be rolled back by booting the previous snapshot. A program that gets root on
the node still cannot quietly change the installed system and a node is
either on the old snapshot or the new one, never half-updated.

Leap Micro and not openSUSE MicroOS, because Leap Micro has stable releases
and MicroOS is rolling. SUSE's RKE2 support matrix lists SLE Micro, the
commercial edition Leap Micro is rebuilt from, but not Leap Micro itself. HKC
tests Leap Micro; the role also accepts SLE Micro for organisations that want
vendor support. Whether SLE Micro 6 reports the `ID` the role expects
(`sl-micro`) has not been checked on a real SLE Micro machine.

## RKE2

RKE2 is Rancher's Kubernetes distribution, designed to pass the CIS
Kubernetes Benchmark. With `profile: cis` it turns on most of its hardening by
itself: pod security `restricted`, network policies for its own namespaces,
no anonymous API access, strict file permissions.

HKC installs RKE2 from Rancher's **signed RPM repository**, not with RKE2's
install script. On Leap Micro the script picks a tarball, which does not
install RKE2's SELinux policy; the RPM does. Packages and repository metadata
are both signature-checked against a vendored key whose fingerprint is
pinned. On top of the profile, HKC adds what RKE2 leaves to the operator; see
[Hardening, setting by setting](hardening.md).

## Cilium

RKE2 installs Cilium from its own chart; HKC only changes the chart's values.
One tool does three jobs:

- **Default deny.** One cluster-wide policy gives every pod outside
  `kube-system` no traffic in or out, except DNS, including in namespaces
  created later. See [Network traffic](network-traffic.md).
- **Encryption between nodes.** Pod traffic between nodes is encrypted with
  WireGuard.
- **Host firewall.** Instead of firewalld, which RKE2 advises against, the
  node's firewall is a Cilium policy that RKE2 applies and keeps applied.

## Traefik

Traefik is the ingress controller RKE2 ships and patches as its default, so
it is no extra component for HKC to track. HKC makes it redirect plain HTTP
to HTTPS, refuse TLS older than 1.2 and turns its dashboard off.

## Longhorn

A cluster that is "ready to use" needs persistent volumes. Longhorn provides
replicated block storage on the nodes' own disks, without a storage array.
HKC makes every volume LUKS2-encrypted with a key you keep outside the
cluster, turns off its usage reporting, upgrade checker and web UI and keeps
its namespace under the network default deny. See [Storage](storage.md).

## Pod security and admission policies

Pod Security `restricted` is Kubernetes' strictest built-in standard. HKC
adds what it does not cover (a read-only root file system, a non-root group,
resource requests and limits, no long-lived tokens, approved registries) as
Kubernetes' **built-in** `ValidatingAdmissionPolicy` and
`MutatingAdmissionPolicy`. They run inside the API server: nothing to deploy,
patch or keep available and no separate webhook whose outage blocks
admission. See [Deploying workloads](deploying-workloads.md).

## Tetragon

Tetragon watches processes, file access and network connections on every
node with eBPF and writes what it sees as JSON lines to a file the log sender
picks up. It comes from the same makers and the same eBPF base as Cilium and
it can enforce as well as detect, though HKC's rules only observe. It has
fewer ready-made rules than Falco, so HKC ships its own starting set. See
[Runtime detection](runtime-detection.md).

## Fluent Bit

Fluent Bit is small, a graduated CNCF project and buffers to disk when the
destination is down. It sends the API audit log, the journal, auditd,
container logs and Tetragon's events to one destination you choose: syslog
over TLS, which most SOCs and SIEMs take, or OpenTelemetry over HTTPS. It is
only installed once you name a destination. See [Logging](logging.md).

## kured

Leap Micro installs updates every night into a new snapshot. kured, the
Kubernetes Reboot Daemon, reboots the nodes that need it one at a time,
draining each first and never forcing a reboot past a failed drain. See
[Updates and upgrades](updates-and-upgrades.md).

## Sigstore policy-controller and Trivy Operator

Kubernetes cannot check an image signature on its own. Sigstore's
policy-controller does only that, in the namespaces you label. Kyverno could
also do it, but it would bring a second policy engine next to the built-in
admission policies. Trivy Operator scans the images of running workloads and
writes a report next to each; the audit counts the findings. Scanning needs a
vulnerability database that changes daily, so it is a component that phones
out by design and HKC limits where it may go. See
[Supply chain](supply-chain.md).

## kube-bench

The audit runs kube-bench, the common open-source runner for the CIS
benchmark, next to HKC's own checks, which cover what kube-bench does not:
SELinux, the read-only system, SSH, the running API server and kubelet flags,
etcd, certificates, encryption, backups, logging, detection and the supply
chain. See [The audit](the-audit.md).

## Rancher (optional)

Stock Rancher as a management UI for the HKC cluster itself, off by default.
It is a large component with its own security history, so only those who
want it get it. See [The Rancher add-on](rancher.md).

## Ansible

HKC is an Ansible collection because it runs from outside the cluster, needs
nothing on your machine but Ansible and fits teams that already use it. The
role is HKC's own and small, not built on an existing RKE2 role: the existing
ones target RHEL and Ubuntu with many options and do not support a read-only
OS. Installing RKE2 is a few steps; the hardening around it is the real work.

## Considered and left out

| Left out | Why |
|---|---|
| A fork of RKE2, or of Rancher's UI | Not feasible for one maintainer and it would add nothing over upstream's own fixes |
| firewalld | RKE2's known issues say it should stay off on RKE2 nodes; Cilium's host firewall does the job as a Kubernetes object |
| Kyverno, OPA Gatekeeper, Kubewarden | Another engine to run and patch; the built-in admission policies cover HKC's rules |
| Kubescape in the audit | Its rules repeated what HKC's admission policies already enforce and its checks already test and it downloads its rule sets at scan time, unpinned |
| Falco | Tetragon shares Cilium's eBPF base and makers |
| cert-manager | One more component with its own webhook and controllers. Certificates for applications and for Rancher are yours to provide; you can install cert-manager yourself |
| Hubble (Cilium's flow logs and UI) | Another component and its UI would be one more web page to protect. A possible later addition |
| A Prometheus or metrics stack | Not part of hardening; Tetragon's metrics server is off so it does not listen on every node address |
| Longhorn's web UI | It has no login; not running it also means one service account token fewer |
| Traefik's dashboard | A management page nobody needs is one less thing to protect |
| RKE2's security responder | It sends cluster metadata to a SUSE service every 8 hours. A hardened cluster sends nothing out that you did not choose |
| `EventRateLimit` and `AlwaysPullImages` admission plugins | See [Hardening](hardening.md#admission-plugins-cis-leaves-to-a-decision) |
| FIPS-validated cryptography | Only the US DISA STIG asks for it and RKE2's FIPS builds do not cover Cilium. A published exception (`CP-10`) |
| Disk encryption on the nodes | An unattended node needs a way to unlock at boot, which depends on your hardware. Strongly advised; see [Tips](tips.md) |
| Limits on the nodes' own outgoing traffic | Nodes need package repositories, registries and time servers and every operator's sources differ; a wrong list would stop updates |
| Cilium replacing kube-proxy | A larger change to RKE2's defaults that needs its own test round |
