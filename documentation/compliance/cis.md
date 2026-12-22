# CIS mapping

> A working mapping, not a certification. See the note on the
> [Compliance](README.md) page.

## Which benchmark

The audit runs **kube-bench 0.17.0** with its benchmark **`rke2-cis-1.9`**,
the newest RKE2 configuration kube-bench ships. The CIS numbers on this page
are kube-bench's numbers for that benchmark, so you can compare them directly
with `kube_bench.failed` in the audit report.

kube-bench trails Kubernetes: `rke2-cis-1.9` was written for older Kubernetes
versions than the 1.37 HKC runs. A clean result shows what kube-bench can
check, not formal CIS compliance for the newest release. The CIS benchmark
itself was not read (it needs registration); the numbers come from RKE2's
hardening guide and kube-bench's configuration.

## Two sources of CIS evidence

1. **kube-bench's own result**, `kube_bench` in the report: every test of the
   benchmark, with the published exceptions listed in
   [The audit](../the-audit.md#kube-bench-exceptions). A kube-bench failure
   that is not a published exception fails the audit.
2. **HKC's checks**, which prove the controls behind the items below. The CIS
   summary in the report's `frameworks` counts only these, not kube-bench's
   results.

## Items and the controls behind them

| CIS item (`rke2-cis-1.9`) | Topic | HKC control |
|---|---|---|
| 1.1.1 to 1.1.10, 1.1.13 to 1.1.18 | Control-plane file permissions and ownership | `CP-9` |
| 1.1.11, 1.1.12 | etcd data folder permissions and ownership | `SEC-5` |
| 1.1.19, 1.1.21 | PKI files and keys | `CP-7` |
| 1.2.1 | No anonymous requests to the API server | `CP-2` |
| 1.2.3 | DenyServiceExternalIPs | `NET-7` |
| 1.2.6 to 1.2.8 | Authorisation modes (not AlwaysAllow; Node; RBAC) | `CP-3` |
| 1.2.14 | NodeRestriction | `CP-4` |
| 1.2.16 | Audit log path | `LOG-1` |
| 1.2.17 to 1.2.19 | Audit log rotation | `LOG-2` |
| 1.2.27, 1.2.28 | Encryption of Secrets at rest | `SEC-3` |
| 1.2.29 | API server cipher suites | `CP-5` |
| 1.3.2, 1.3.7, 1.4.1, 1.4.2 | Controller manager and scheduler: profiling off, local addresses | `CP-8` |
| 2.1 to 2.7 | etcd TLS and client certificates | `SEC-1` |
| 3.1.1 to 3.1.3 | No client certificates, tokens or passwords for people | `IAM-1` |
| 3.2.1, 3.2.2 | An audit policy that covers the key concerns | `LOG-1` |
| 4.1.1 to 4.1.10 | Kubelet file permissions and ownership | `NODE-6` |
| 4.2.1, 4.2.2, 4.2.4 | Kubelet: no anonymous requests, webhook authorisation, read-only port off | `NODE-5` |
| 4.2.10 | Kubelet certificate rotation | `CP-7` |
| 4.2.12 | Kubelet cipher suites | `NODE-7`, `CP-5` |
| 4.2.13 | Pod PID limit | `NODE-7` |
| 5.1.1 | cluster-admin used only where needed | `IAM-4` |
| 5.1.2 | Access to Secrets minimised | `SEC-6` |
| 5.1.3, 5.1.4, 5.1.8 | No wildcards; pod creation, bind, impersonate and escalate rights minimised | `IAM-5` |
| 5.1.5, 5.1.6 | Default service accounts unused; tokens mounted only where needed | `IAM-6` |
| 5.1.7 | No `system:masters` group for daily use | `IAM-3` |
| 5.2.1 to 5.2.13 | Pod security admission and its restrictions | `WL-1` |
| 5.3.1, 5.3.2 | The CNI supports network policies; every namespace has one | `NET-1`, `NET-2` |
| 5.4.1 | Secrets as files, not environment variables | `SEC-7` |
| 5.5.1 | Image provenance | `SC-1` |
| 5.7.2 | The default seccomp profile in pods | `NODE-8` |
| 5.7.4 | The default namespace is not used | `WL-5` |

Notes:

- `NODE-8` maps to 5.7.2 because `rke2-cis-1.9` has no kubelet seccomp item;
  the kubelet's setting gives every pod the default profile.
- 1.2.9 (EventRateLimit) and 1.2.11 (AlwaysPullImages) are not mapped: HKC
  records a decision for them instead of turning them on
  ([Hardening](../hardening.md#admission-plugins-cis-leaves-to-a-decision)).
- Items kube-bench reports as manual or warnings are not listed unless an HKC
  check proves them.
- Changing `hkc_kube_bench_benchmark` makes the lint fail until the CIS
  references are reviewed for the new benchmark's numbers.
