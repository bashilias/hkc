# Versions and release notes

A release must name what it was tested with (`UPD-1`) and list the
components it installs (`SC-6`). This page does both.

## HKC 0.1.0 (beta)

The first public version. **Beta: do not use it in production.**

### Tested with

| What | Version |
|---|---|
| Operating system | openSUSE Leap Micro 6.2 (`kernel-default`) |
| RKE2 | 1.37.x, from Rancher's RPM repository (`slemicro` build). The settings were researched against v1.37.4+rke2r1 |
| Kubernetes | 1.37, as shipped by RKE2 |
| Ansible | ansible-core 2.18 or newer (the collection's `requires_ansible`) |
| kube-bench | 0.17.0, benchmark `rke2-cis-1.9` |

SLE Micro is accepted by the role's OS check (`sl-micro`) but has not been
tested.

### Components HKC installs or configures

Versions are pinned in `roles/hkc/defaults/main.yml`, with a checksum for
every download and a digest for every image HKC sets.

| Component | Chart | Application | Pinned by |
|---|---|---|---|
| Cilium | RKE2's `rke2-cilium` (1.20.505 in RKE2 1.37.4) | 1.20.5 | The RKE2 release |
| Traefik | RKE2's `rke2-traefik` (43.1.1 in RKE2 1.37.4) | 3.8.1 | The RKE2 release |
| Longhorn | 1.13.1 | 1.13.1 | Chart SHA-256 |
| Tetragon | 1.8.0 | 1.8.0 | Chart SHA-256, image digest |
| Fluent Bit | 0.59.1 | 5.2.2 | Chart SHA-256, image digest |
| kured | 6.1.0 | 1.23.0 | Chart SHA-256, image digest |
| Sigstore policy-controller | 0.10.8 | 0.13.1 | Chart SHA-256, image digests |
| Trivy Operator | 0.39.0 | Operator 0.37.0, Trivy 0.77.0 | Chart SHA-256, image digests |
| Rancher (optional, off by default) | 2.16.0 | 2.16.0 | Chart SHA-256, image digests |
| kube-bench (audit only) | | 0.17.0 | SHA-256 |

The Cilium and Traefik versions are what RKE2 1.37.4 shipped; a later 1.37
patch release may bring newer ones.

### What the automated VM test covers

The VM test (`tests/vm/run.sh`) builds the cluster twice (the second run must
change nothing), audits it and proves from outside and inside: the host
firewall, HTTPS-only ingress, secrets encryption and key rotation, the
network rules, the workload and token rules, the sample application under
`restricted`, an encrypted volume, an etcd snapshot restore, kured reboots
without downtime, a volume backup and restore through S3, the API audit log,
log shipping over syslog and OpenTelemetry with an outage, Tetragon's
detections, the registry allowlist, signature checks, vulnerability reports,
OIDC sign-in and that the role and the audit refuse a node with SELinux
permissive.

The pipeline runs it nightly and on every change, on a single node. Several
nodes (`HKC_SERVERS`, `HKC_AGENTS`) run on the maintainer's machine.

### Not yet run on a VM

Upgrading to the next RKE2 minor version, node removal and adding a node to a
running cluster, webhooks across servers, the supply chain end to end with
your own registry, the framework mapping as read by a person, Rancher and
sign-in with a real identity provider. The [testing guide](testing-guide.md)
covers each.

### Known risks in this release

- Rancher 2.16.0 lacks three Fleet fixes; accepted by the maintainer
  ([Rancher](rancher.md#known-risks)). Rancher is off by default.
- Leap Micro 6.2's open-iscsi 2.1.12 and Longhorn
  ([Storage](storage.md#known-risk-open-iscsi)).
- RKE2's `secretbox` provider is labelled experimental by RKE2
  ([Hardening](hardening.md#rke2s-configuration-etcrancherrke2configyaml)).
