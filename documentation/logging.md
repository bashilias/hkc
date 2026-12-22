# Logging

HKC gives you two things: an API audit log that actually records something,
and a log sender that ships everything off the cluster to a receiver you run.
Where to find each log on a node is in
[Finding logs](how-to/find-logs.md).

## The API server's audit log

With its CIS profile RKE2 turns the audit log on, but with a policy of a
single rule, `level: None`: the log flags are set and nothing is logged. HKC
writes its own policy (`/etc/rancher/rke2/hkc-audit-policy.yaml`) and points
RKE2 at it. The API server reads the policy at start only, so a change
restarts RKE2. The log is written to
`/var/lib/rancher/rke2/server/logs/audit.log` on each server.

The first matching rule decides how much of a request is recorded:

| Requests | Level | Why |
|---|---|---|
| Health and version URLs, by signed-in callers | None | Probes every few seconds; nothing to learn. Requests that fail to sign in reach the last rule and are recorded |
| Leases and events: reads and writes | None | Leader election and events are written every few seconds by every controller. Deleting them is still recorded |
| Kubelets updating `nodes/status` and `pods/status` | None | Status reports, many per minute |
| Secrets, `serviceaccounts/token`, TokenReviews | Metadata | Who touched which Secret or got which token and when; never the content. Reads of Secrets by system components are recorded too: a stolen system account reading Secrets must show |
| SelfSubjectReviews (`kubectl auth whoami`) | RequestResponse | Sign-in: the response shows who the API server took the caller for |
| Reads by the control plane, the nodes and `kube-system` service accounts | None | Constant background traffic. Their writes are still recorded |
| ConfigMaps | Metadata | Like Secrets: credentials end up in them too often |
| `pods/exec`, `attach`, `portforward` | Request | A shell in a container; the command is in the request URI |
| Changes to pods, namespaces (pod security labels), RBAC, admission policies and bindings, certificate requests | RequestResponse | The changes that grant or widen access; the full objects are the evidence |
| Changes to chart settings (Cilium, Traefik), the log sender's chart, network policies, Tetragon's tracing policies, API services, service accounts and workloads | Request | What is logged, sent and allowed |
| Everything else, other reads included | Metadata | Who, what, when, without bodies |

Stages are recorded once (`omitStages: RequestReceived`) and server-side
apply bookkeeping is left out (`omitManagedFields: true`), to keep the log
smaller. The audit checks the running API server's flag, the file and that
the log was written in the last ten minutes (`audit-policy-hkc`). The VM test
(`tests/vm/audit-log.sh`) makes each kind of change, finds it at its level,
and checks that a Secret's value, a ConfigMap's value and a token never appear
in the log.

**Rotation.** RKE2 keeps 30 days, at most 10 old files of at most 100 MB.
HKC keeps that: no source gives a binding retention period and long-term
storage belongs off the cluster, where a node failure or an attacker on the
node cannot take it. The audit checks the three flags (`audit-log-rotation`).

## Sending logs off the cluster

Off until you set `hkc_log_destination`. The receiving side (a SIEM or log
store) is yours. Without a destination the audit reports
`log-sender-running` as `operator`; with one it checks that Fluent Bit runs
and is ready on every node.

```yaml
# Syslog over TLS (RFC 5424, RFC 5425 framing)
hkc_log_destination:
  type: syslog
  host: siem.example.com
  port: 6514
  cidrs: ["203.0.113.20/32"]   # the receiver's addresses, for the network rule
  ca: "{{ vault_siem_ca }}"     # optional; default: the image's trust store
  # optional: server_name, client_cert, client_key
```

```yaml
# OpenTelemetry logs over HTTPS
hkc_log_destination:
  type: otlp
  host: otel.example.com
  port: 4318
  cidrs: ["203.0.113.30/32"]
  headers:
    Authorization: "Bearer {{ vault_otel_token }}"
  # optional: uri (default /v1/logs), ca, server_name, client_cert, client_key
```

### What is sent

| Source | From |
|---|---|
| The API server's audit log | Servers |
| The systemd journal | Every node |
| auditd's log | Every node |
| Container logs | Every node |
| Tetragon's events (`/var/log/tetragon/*.log`) | Every node, while Tetragon is on |

New files are read from the start, so a rotated audit log loses nothing.
Lines over 8 MB (audit) or 1 MB (other sources) are skipped rather than
stopping the file.

### How it is set up

| Setting | Value | Why | Control |
|---|---|---|---|
| Fluent Bit chart and image | Chart 0.59.1 and image 5.2.2, checksum and digest pinned; the image from `ghcr.io` | Pinned and verified. The chart's default registry forwards to Docker Hub; GitHub's registry serves the same image without Docker Hub's pull limits | `SC-4` |
| Namespace `hkc-logging`, pod security `privileged` | A platform namespace only while a destination is set | Reading the node's log files needs hostPath volumes, which only `privileged` allows. Listed only while it exists, so nobody can create a namespace of that name to escape the workload rules | `WL-1`, `NET-2` |
| Mounts | `/var/log`, `/run/log/journal`, `/etc/machine-id` and the API server's log folder read-only; `/var/lib/hkc/fluent-bit` writable, root only | Only what it reads, plus its own buffer and read positions | `LOG-3` |
| Security context | Root with no capabilities, read-only root file system, no privilege escalation, `RuntimeDefault` seccomp, SELinux type `spc_t` | The log files belong to root, who reads them without any capability. SELinux keeps containers away from log files; this is a published exception, see [The audit](the-audit.md#containers-selinux-does-not-confine) | `NODE-2`, `WL-3` |
| No service account token, no RBAC | Kubernetes names come from the log file names | The usual setup reads every pod in the cluster through the API; the file name already holds namespace, pod and container | `IAM-6` |
| Buffer | Every record on disk before it is sent, kept until the receiver took it; retries never stop and come at least once a minute | Nothing is lost while the receiver is down, up to the buffer's size | `LOG-4` |
| `hkc_log_buffer_limit` | 2G | The buffer cannot fill the node's disk. When it is full, the oldest records are dropped; how long an outage it covers depends on your log volume | `LOG-4` |
| Syslog | RFC 5424 over TLS, octet counting (RFC 5425), messages up to 64 KiB (`hkc_log_syslog_max_size`) | What most SOCs accept. RFC 5424's 2048 bytes would cut most audit events. The host name is the node; the app name is the source (`kube-apiserver-audit`, `auditd`, `tetragon`, the journal's identifier, `container`). Syslog has no acknowledgement: what is in flight the moment the receiver dies can be lost | `LOG-3` |
| OpenTelemetry | Logs over HTTPS to `/v1/logs`, the message as body and the other fields as attributes | Each request is acknowledged, so nothing is lost when a receiver fails | `LOG-3` |
| TLS | Certificate chain **and** host name verified, TLS 1.2 at least; your CA, optional `server_name` and client certificate | Fluent Bit checks the chain by default but not the name; HKC turns that on | `CP-5`, `LOG-3` |
| Credentials | The output section (with any headers), the CA, the client certificate and key are files from the Secret `hkc-log-destination`; a change restarts the pods | Never in the repository, a file on the node's disk, an environment variable or Ansible's output | `SEC-7` |
| Network rule `hkc-logging` | Out to `cidrs` on `port`; in from the node to the health port 2020 | Fluent Bit reaches only the receiver | `NET-2` |

The VM test (`tests/vm/logging.sh`) runs a receiver with a self-signed
certificate passed as `ca`, installs the sender twice (the second run must
change nothing), finds an audit event, a journal entry, a Tetragon line and a
container log at the receiver, stops the receiver, causes events, starts it
again and finds them; then switches to OpenTelemetry and finds an audit event
and the Authorization header.

### Switching it off

Removing `hkc_log_destination` uninstalls the chart and the namespace on the
next run. It leaves `/var/lib/hkc/fluent-bit` on the nodes, which may hold
logs not yet sent. This is the one component that HKC removes when you
switch it off.
