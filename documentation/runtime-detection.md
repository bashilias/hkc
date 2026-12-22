# Runtime detection: Tetragon

Admission rules and network policies decide what may start and where it may
connect. Tetragon watches what actually happens once something runs: which
processes start, which sensitive files are read, which privileges are asked
for. It uses eBPF in the kernel, on every node and writes what it sees as
JSON lines to `/var/log/tetragon/tetragon.log`. The log sender ships that file
to your receiver. Tetragon is on by default (`hkc_tetragon_enabled`).

How to read the events: [Reading Tetragon events](how-to/read-tetragon-events.md).

## What it records

Every rule only **records**. There is no enforcement and no kill action, so a
wrong rule cannot break a workload. Every rule watches processes in pods only
(`podSelector: {}`); the node's own processes are in the journal instead.
Every HKC rule carries the tag `hkc.log-6` and a message starting with `HKC:`,
for the alerting side.

| What you want to know | How Tetragon sees it | Notes |
|---|---|---|
| A shell or new process in a container | No rule needed: Tetragon reports every exec (`process_exec`) with the binary, its arguments, its parent, the pod and the user | Select shells at your receiver by binary (`sh`, `bash`, `ash`, `dash`, `zsh`) and other unexpected processes by comparing with what the image normally runs |
| A process running as root in a pod | No rule needed: the user ID is in every exec event (`process_credentials.uid` 0) | Pod security `restricted` forbids root outside the system and platform namespaces, so elsewhere this should never appear |
| A service account token is read (`hkc-sensitive-files`) | Reads of files under `/var/run/secrets/kubernetes.io/serviceaccount/` or `/run/secrets/kubernetes.io/serviceaccount/` | A stolen token is the usual next step from a compromised pod to the API. Programs that use the API re-read their token about once a minute, so there is at most one event per thread and file per minute. Only the default mount path is watched |
| `/etc/shadow` or `/etc/gshadow` is read (`hkc-sensitive-files`) | Any access to those files | Password hashes; nothing in a container needs them. Only accesses that pass the file's permissions are seen |
| A pod connects to a cloud metadata service (`hkc-metadata-access`) | `tcp_connect` to the addresses in `hkc_net_metadata_cidrs` | The network rule already drops the packets; this records which pod tried |
| A process asks for root's ID or more capabilities (`hkc-privilege-change`) | `setuid`, `setgid`, `setreuid`, `setregid`, `setresuid`, `setresgid`, `setfsuid`, `setfsgid` asking for ID 0; `capset` adding capabilities; a user namespace created without `CAP_SYS_ADMIN` | Refused attempts are recorded too. ID changes have no rate limit (with Tetragon 1.8.0 a limit dropped even the first call); `capset` has one event per thread and value per minute. 32-bit system calls are not hooked |

A change to admission settings, anonymous requests and pods created by a
pod's service account are not Tetragon's job: they are API requests, recorded
by the API server's [audit log](logging.md).

The audit checks that Tetragon runs on every node, writes its export file and
has all three rules loaded and enabled (`tetragon-on-every-node`,
`tetragon-writes-export`, `tetragon-rules-loaded`). The VM test
(`tests/vm/tetragon.sh`) triggers each rule from a test pod that passes HKC's
admission rules and finds the event in the export file.

## How it is set up

| Setting | Value | Why | Control |
|---|---|---|---|
| Chart and image | Tetragon 1.8.0, chart checksum and image digest pinned | Every download is pinned and verified. Cilium publishes no provenance file for the chart, so the checksum is the only verification | `SC-4` |
| Namespace | `kube-system` | A node agent belongs with the cluster's own components and it needs host access, which `kube-system` allows | `WL-1`, `NET-2` |
| Tetragon's operator | Off; Helm installs the resource types | One deployment, image and service account with write access to CRDs fewer. The agent's own role only reads, with no wildcards | `IAM-5` |
| Export | To `/var/log/tetragon/tetragon.log`, mode `600`, folder `0700`; no sidecar copying it to the pod log | The file the log sender reads; root only, because events contain command lines and file names. A sidecar would store and collect every event twice | `LOG-5` |
| Rotation | 50 MB per file, 5 old files, not compressed (`hkc_tetragon_export_max_mb`, `hkc_tetragon_export_backups`) | At most 300 MB on the node. Old files are not compressed because compression replaces a file the log sender may still be reading | `LOG-5` |
| Left out of the export | The kubelet's exec health probes and processes outside pods | Noise. Unlike the chart's default, `kube-system` is **not** left out: Traefik there faces the internet and a shell in it is exactly what to see | `LOG-5` |
| Process credentials | On | Every exec event carries the user IDs and capabilities | `LOG-6` |
| Metrics | Off | The agent runs on the host network; its metrics server would listen on every address of the node. HKC runs no Prometheus | `NET-9` |
| gRPC | The chart's default: a Unix socket, `/var/run/tetragon/tetragon.sock` | The `tetra` command in the pod uses it. No TCP listener | `NET-9` |
| Health server | Port 6789 on the node | The kubelet's probes call it. It answers health status only and the host firewall drops it from outside the cluster | `NODE-9` |
| SELinux | Type `spc_t` | The usual container type may not load eBPF programs or read the host's `/proc`. Cilium's agent gets `spc_t` for the same reason. A published exception | `NODE-2` |
| Seccomp | The runtime's default | containerd's default profile allows what Tetragon needs to a container holding `CAP_SYS_ADMIN`. Cilium's agent runs unconfined; Tetragon does not need to | `NODE-8` |
| Priority | `system-node-critical` | A security agent should be the last pod a node evicts under memory pressure | `LOG-5` |
| Resources | None set (the chart's default) | To be measured on a loaded cluster before setting numbers | |

Left out on purpose: the runtime hooks, the gRPC TLS listener and its
certificate jobs, `gops` and `pprof`. Nothing in the chart or the agent
reports usage or checks for updates; the agent connects to the Kubernetes API
only.

## Things to know

- **Switching it off later does not remove it.** `hkc_tetragon_enabled: false`
  stops the role from managing Tetragon. Remove the `HelmChart` and its file
  in RKE2's manifests folder yourself.
- **Not verified:** on a node with Secure Boot, Leap Micro's kernel may run
  in lockdown mode. Tetragon fails in the `confidentiality` mode; whether the
  `integrity` mode is enough for these observe-only rules has not been
  tested.
- **Alerting is yours.** Tetragon records; deciding which events wake someone
  up happens at your receiver.
