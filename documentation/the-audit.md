# The audit

HKC can prove its own hardening. The audit runs on every node, checks what is
really there (the running processes, the cluster's objects, the files), runs
the CIS benchmark with kube-bench and writes one JSON report per node. The
VM test runs the same audit, so what the pipeline proves is what you get.

## Running it

```sh
ansible-playbook -i inventory.yml bashilias.hkc.audit
```

It runs on every node in `hkc_servers` and `hkc_agents` and changes nothing
except a working folder, `/var/lib/hkc/audit`, on each node. It writes one
report per node to `hkc-audit/<node>.json` in the folder you run it from (set
`hkc_audit_report_dir` to change that) and the playbook fails if any check
fails or kube-bench fails a test that is not a published exception.

Servers run more checks than agents: agents hold no admin credential, so the
cluster-wide and control-plane checks run on the servers only. On agents,
kube-bench runs only the benchmark's node section.

## What it runs

| Part | What it covers | Why |
|---|---|---|
| HKC's own checks (`roles/hkc/templates/hkc-checks.sh.j2`) | What HKC sets and what RKE2's benchmark does not test: SELinux, the read-only system, SSH, kubelet and API server flags, etcd, certificates, secrets encryption, network rules, logging, Tetragon, supply chain, backups | Only where kube-bench does not already cover a control |
| kube-bench 0.17.0, benchmark `rke2-cis-1.9` | The CIS benchmark for RKE2 | The benchmark auditors know. Version and checksum pinned in the defaults |

Rules every check follows: it only reads, never changes the node; it names the
controls it proves; it proves the effect where it can (the running process, a
refused request), not only that a file contains a value; and when it fails it
prints what it found.

## Results: pass, fail, operator

Every check ends in one of three results:

- **pass**: the control is in place and `evidence` shows what the check saw.
- **fail**: it is not. `evidence` shows what was found instead.
- **operator**: the control needs something only you can provide, such as an
  identity provider or backup storage. It is never counted as a pass. Inside
  the check script this is exit status 3.

What turns an `operator` result into a pass:

| Check | Becomes a real check when you set |
|---|---|
| `oidc-sign-in` | `hkc_oidc_issuer_url` and `hkc_oidc_client_id` |
| `mfa-at-sign-in` | Never: multi-factor sign-in is your identity provider's to enforce |
| `etcd-snapshots-off-node` | `hkc_etcd_s3` |
| `volume-backups-scheduled` | `hkc_longhorn_backup` |
| `log-sender-running` | `hkc_log_destination` |
| `image-signatures` | Label at least one namespace `policy.sigstore.dev/include=true` |
| `rancher-sign-in` | An identity provider in Rancher (only with Rancher on) |
| `servers-survive-one-loss` | Not an `operator` result by default: fewer than three servers, or an even number, **fails**. With `hkc_single_server_ok: true` it reports `operator` instead, the accepted risk of a small cluster |

## Reading the report

One JSON document per node:

```json
{
  "node": "hkc-node1",
  "time": "2026-12-21T15:00:00Z",
  "hkc_version": "0.1.0",
  "versions": {"rke2": "1.37.4+rke2r1-0.leapmicro6.2", "kubernetes": "v1.37.4+rke2r1",
               "os": "openSUSE Leap Micro 6.2", "kernel": "6.12.0-160000.9-default"},
  "checks": [
    {"name": "selinux-enforcing", "controls": ["NODE-2"], "result": "pass", "evidence": "Enforcing",
     "frameworks": {"nis2": ["6.3", "6.9"], "cis": [], "bsi": ["SYS.1.6.A17", "SYS.1.6.A21"], "iso27001": ["A.8.9"]}}
  ],
  "kube_bench": {"benchmark": "rke2-cis-1.9", "version": "0.17.0", "enforced": true,
                 "pass": 79, "fail": 1, "warn": 40, "info": 7,
                 "failed": ["5.1.3"],
                 "excepted": [{"test": "5.1.3", "reason": "Kubernetes' own storage version migrator ..."}],
                 "unexplained": []},
  "frameworks": {
    "nis2": {"name": "NIS2, Implementing Regulation (EU) 2024/2690, annex", "requirements": 13,
             "pass": 10, "fail": 0, "operator": 3, "results": {"3.2": "pass", "4.2": "operator"}}
  },
  "vulnerabilities": {"...": "only while Trivy Operator is on"},
  "result": "pass"
}
```

The numbers above are an illustration, not a real run.

- **`checks`**: one entry per check, with its controls, result, evidence and
  framework references.
- **`kube_bench`**: the benchmark's totals. `failed` lists every failed test,
  `excepted` the ones covered by a published exception (with the reason) and
  `unexplained` the rest. `enforced` shows whether kube-bench failures fail
  the audit (`hkc_audit_enforce_kube_bench`, on by default).
- **`result`** for the node is `fail` if any check fails, or if `unexplained`
  is not empty while kube-bench is enforced.
- **`vulnerabilities`** (servers only): with Trivy Operator on, the number of
  vulnerability reports and the findings per namespace and severity. Reported
  only; never part of `result`.
- **`frameworks`**: see [Framework references](#framework-references) below.

## The checks

Every check, by area. "Servers" means it runs on servers only.

| Area | Checks |
|---|---|
| Node (all nodes) | `system-read-only`, `selinux-enforcing`, `rke2-selinux-installed`, `rke2-selinux-loaded`, `selinux-labels-match-policy`, `no-selinux-denials`, `nm-ignores-cilium`, `clock-synchronised`, `sshd-no-root-login`, `sshd-no-passwords`, `sshd-no-keyboard-interactive`, `sshd-no-x11`, `sshd-no-sha1-macs` |
| Kubelet (all nodes) | `kubelet-ensure-secret-pulled-images`, `kubelet-seccomp-default`, `kubelet-pod-max-pids`, `kubelet-tls-min-version`, `kubelet-tls-ciphers`, `old-images-removed`, `old-snapshots-removed` |
| Updates (all nodes, while kured is on) | `updates-reboot-through-kured`, `update-timer-on`, `rebootmgr-off`; on servers also `kured-on-every-node` |
| Cluster health (servers) | `node-ready`, `cilium-ready`, `pods-healthy`, `unconfined-only-where-published` |
| Network (servers) | `pod-traffic-encrypted`, `network-rules-in-force`, `no-security-responder` |
| etcd and certificates (servers) | `servers-survive-one-loss`, `etcd-client-cert-auth`, `etcd-peer-client-cert-auth`, `etcd-runs-as-etcd`, `etcd-data-closed`, `certificates-within-limits`, `ca-keys-root-only` |
| Identity and workloads (servers) | `oidc-sign-in`, `mfa-at-sign-in`, `default-sa-no-token`, `pod-security-exempts-system-only`, `workload-exceptions` |
| Storage and backups (servers) | `default-storage-encrypted` and `volume-backups-scheduled` (while Longhorn is on), `etcd-snapshot-schedule`, `etcd-snapshots-off-node` |
| Logging (servers) | `audit-policy-hkc`, `audit-log-rotation`, `log-sender-running` |
| Runtime detection (servers, while Tetragon is on) | `tetragon-on-every-node`, `tetragon-writes-export`, `tetragon-rules-loaded` |
| Supply chain (servers) | `image-registry-allowlist`, `image-signatures`, `vulnerability-scanning` |
| API server (servers) | `apiserver-refuses-anonymous`, `apiserver-admission-plugins`, `apiserver-tls-min-version` |
| Rancher (servers, while Rancher is on) | `rancher-running`, `rancher-serves-operator-cert`, `rancher-requires-sign-in`, `rancher-nothing-leaves`, `rancher-pod-security`, `rancher-upgrades-with-role`, `rancher-sign-in`, `rancher-audit-log` |

`workload-exceptions` passes with "none" when no namespace carries the label
`hkc-workload-exception=true`; otherwise it lists them as `operator`, so every
exception is visible for review.

## kube-bench exceptions

A few kube-bench tests fail for reasons HKC accepts. They are listed in the
defaults (`hkc_kube_bench_exceptions` and the `_longhorn`, `_policy_controller`,
`_trivy` and `_rancher` lists added while those components are on). An
exception covers a failure only if **every** finding kube-bench marks
non-compliant matches the exception's pattern, so a new object with the same
problem still fails the audit.

| Test | What fails | Why it is accepted |
|---|---|---|
| 5.1.3 (no wildcards in roles) | `system:controller:storage-version-migrator-controller` | A role built into Kubernetes for its storage version migrator, which must list and patch every resource type. kube-bench's allowlist of system roles is older than this controller |
| 5.1.3, while Longhorn is on | Longhorn's role `longhorn` and cluster role `longhorn-role` | Longhorn manages its own custom resources with wildcard verbs. Limited to those two names |
| 5.1.6 (tokens mounted only where needed), while Longhorn is on | Pods in `longhorn-system` on Longhorn's own service accounts | Longhorn's controllers and CSI sidecars use the Kubernetes API. Longhorn's UI, which does not, is not run |
| 5.1.6, while policy-controller or Trivy Operator is on | Their pods in `cosign-system` and `trivy-system` on their own service accounts | Both use the Kubernetes API. Trivy's server and scan jobs mount no token, but their shared account does not say so itself, which kube-bench requires |
| 5.1.3, while Rancher is on | Roles in Rancher's namespaces and the ones Rancher creates (`cattle-global-data`, `fleet-local`, `fleet-default`, `local`, project namespaces `p-…`); the cluster roles `cattle-globalrole-…`, `cluster-owner`, Fleet's, Turtles', the Cluster API controller's and the webhook's | Rancher, Fleet, Turtles and Cluster API manage resources of every kind; Rancher's administrator roles are wildcards by design. **A first estimate from Rancher's charts and source, not yet checked against a real run** |
| 5.1.6, while Rancher is on | Pods in Rancher's namespaces on their own service accounts | Rancher's pods use the Kubernetes API. **Not yet checked against a real run** |

## SELinux: accepted denials

The check `no-selinux-denials` fails on any SELinux denial in the node's audit
log, except those matching `hkc_selinux_known_denials`, which it reports in
its evidence. The denial still happens: nothing in the SELinux policy is
loosened.

| Denial | Why it is accepted |
|---|---|
| `iscsid` is refused `getattr` on `/dev/dm-*` (`fixed_disk_device_t`, block device) | open-iscsi, which Longhorn needs, reads the metadata of the device-mapper devices Longhorn's encrypted volumes create. Leap Micro 6.2's policy has no rule for it. It only reads metadata; backups and restores work with the denial in place (seen in the VM test). A fix belongs in openSUSE's policy |

## Containers SELinux does not confine

The check `unconfined-only-where-published` lists every pod that asks for the
SELinux type `spc_t`, which SELinux does not confine and names its owner.
Owners in `hkc_selinux_unconfined_allowed` are reported in the evidence; any
other fails the check.

| Owner | Why it runs as `spc_t` | What still limits it |
|---|---|---|
| `kube-system/DaemonSet/cilium` | Cilium loads eBPF programs and runs the node's network: interfaces, routes, WireGuard keys. No container type allows that. Cilium's chart, which RKE2 ships, sets `spc_t`; HKC does not change it | Its own capabilities instead of a privileged container and the node's SELinux policy for everything outside the container |
| `kube-system/DaemonSet/tetragon` | Tetragon loads eBPF programs that watch every process, file and connection on the node. It follows Cilium's choice; Tetragon documents no SELinux setting | Its rules only observe; it talks only to the API server |
| `hkc-logging/DaemonSet/fluent-bit` (while a log destination is set) | Fluent Bit reads the node's log files: the API server's audit log, the journal, auditd's log, container logs and Tetragon's events. SELinux keeps `container_t` away from them. The narrower type `container_logreader_t` may not cover auditd's log; to be tried and the exception goes when it works | Root without any capability, no privilege escalation, read-only root file system, the log folders mounted read-only, `RuntimeDefault` seccomp and network traffic only to the log destination |

The Rancher add-on adds no entry: none of its pods asks for `spc_t` or host
access. That it runs as `container_t` without denials has not yet been
checked on a real cluster.

## Framework references

The report says, for every check, which requirements of NIS2, CIS, BSI
IT-Grundschutz and ISO/IEC 27001 it gives evidence for and sums this up per
framework. **This is a working mapping, not legal advice and not a
certification statement**; nobody qualified has reviewed it yet. The mapping
pages are under [Compliance](compliance/README.md).

- Each check has `frameworks`: per framework, the references of every control
  the check names. An empty list means no reference.
- The top-level `frameworks` has one entry per framework: `requirements`
  (how many distinct requirements this node's checks give evidence for),
  `pass`, `fail` and `operator` counts and `results` per requirement. The CIS
  entry also names the `benchmark` its numbers belong to.
- A requirement takes the worst result of its checks: one `fail` fails it,
  otherwise one `operator` makes it `operator`, otherwise it passes. Evidence
  for a requirement is only as strong as its weakest part.

Limits worth knowing:

- **Evidence, not compliance.** A requirement that passes means every check
  HKC maps to it passed on this node, not that the requirement is met.
- **Per control, not per check.** A check gets every reference of every
  control it names, so it can list a reference that a sibling check proves.
- **Only HKC's own checks count.** kube-bench's results are not folded in;
  the full CIS result is in `kube_bench`.
- **Per node.** Servers run more checks, so their summaries cover more
  requirements.

## Downloads

kube-bench is downloaded by each node from its GitHub releases, with the
version and SHA-256 pinned in the defaults. kube-bench does not sign its
releases, so the checksum is the only verification.
