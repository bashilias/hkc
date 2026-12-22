# Configuration reference

Every setting in [`roles/hkc/defaults/main.yml`](../roles/hkc/defaults/main.yml),
grouped by what it is for, with its default and the reason it exists or is set
that way. Set them in your inventory or `group_vars`; secrets always come from
a vault.

HKC's rule is that every setting has a written reason here and every control
it serves has a check. What HKC sets without a variable (RKE2's configuration
file, SSH, the admission policies, chart values) is explained in
[Hardening, setting by setting](hardening.md) and on the page of each
component.

Settings marked **pinned** are versions and checksums that belong together
with the HKC release. Change them only together (version, checksum and image
digests) and only if you know why; the [versions page](versions.md) lists
what was tested.

## Cluster layout and joining

| Setting | Default | Why |
|---|---|---|
| `hkc_node_cidrs` | `[]`; required with more than one node | The host firewall drops what it doesn't know. A joining node is unknown to Cilium until it has joined, so these networks get the join and cluster ports (9345, 6443, 10250, 2379, 2380, 4240, 8472/udp, 51871/udp). Once a node has joined, Cilium knows it and allows its traffic anyway |
| `hkc_rke2_node_ip` | `""` (RKE2 picks the interface with the default route) | Set it per host when the nodes have a separate network for cluster traffic, so etcd, the kubelet and WireGuard use that network |
| `hkc_rke2_server_address` | The first server's `hkc_rke2_node_ip`, else its `ansible_host` | Where joining nodes reach the cluster, without scheme or port. Point it at a load balancer or virtual IP in front of all servers, so nodes can still join while the first server is down |
| `hkc_rke2_token` | `""` | Empty: the first server makes the token and the role reads it from there for each joining node over Ansible's own connection, never logged or shown in a diff. Set it from a vault to be able to rebuild the first server with the same token. A restored etcd snapshot also needs it |
| `hkc_single_server_ok` | `false` | With fewer than three servers, or an even number, the control plane does not survive the loss of one (`DR-6`) and the audit fails. `true` accepts that and reports it as your choice (`operator`). Also lets `remove_node` leave fewer than three servers, or an even number |
| `hkc_rke2_cilium_operator_replicas` | 1 on a single-node cluster, 2 otherwise | Cilium's two operator replicas never share a node; on one node the second would stay pending and the cluster would never look healthy |

## RKE2 version, upgrades and packages

| Setting | Default | Why |
|---|---|---|
| `hkc_rke2_minor` | `"1.37"` | Selects Rancher's package repository for one RKE2 minor version. Patch releases within it arrive with the nightly update. Setting the next minor version and running `site.yml` upgrades the cluster, one node at a time; see [Upgrading RKE2](how-to/upgrade-rke2.md). Must be a quoted string such as `"1.37"`: unquoted, YAML reads `1.40` as the number 1.4, so the role refuses anything that is not a string of the form `major.minor`. Kubernetes upgrades one minor version at a time and never downgrades, so the role refuses any other step and it checks that Rancher's repository publishes the new version before it changes anything. With Rancher on it must stay below `hkc_rancher_kube_below` |
| `hkc_upgrade_drain_timeout` | `900s` | Longest wait for a node to drain before an upgrade or removal. A drain that cannot finish (a PodDisruptionBudget nobody can satisfy, Longhorn holding a volume's last replica) stops the run instead of forcing it |
| `hkc_rke2_rpm_key_fingerprint` | `C8CFF216455126E9B9C918BE925EA29AE257814A` | Rancher's package signing key is vendored in `roles/hkc/files/`; `tools/check-keys.sh` checks it against this fingerprint, so the role never downloads a key at run time |
| `hkc_node_supported_os` | `opensuse-leap-micro`, `sl-micro` | The `ID` values in `/etc/os-release` the role accepts. The only systems HKC is built for; SLE Micro because Leap Micro is its rebuild and SUSE supports RKE2 on it |
| `hkc_rke2_kubeconfig` | `/etc/rancher/rke2/rke2.yaml` | RKE2's admin kubeconfig on servers, which the role and the audit use. Not meant to be changed |
| `hkc_rke2_kubectl` | `/var/lib/rancher/rke2/bin/kubectl` | RKE2's own kubectl. Not meant to be changed |

## Networks and the host firewall

| Setting | Default | Why |
|---|---|---|
| `hkc_admin_cidrs` | `[]`; required | The networks administrators connect from. Only these reach SSH and the Kubernetes API from outside the cluster. The role stops if it is empty, or if Ansible's own connection does not come from one of them, so it cannot lock itself out |
| `hkc_ingress_cidrs` | `["0.0.0.0/0"]` | Who may reach Traefik on ports 80 and 443. Everyone, because serving applications is what it is for. Narrow it to a load balancer's addresses when one sits in front of the nodes; an empty list closes both ports |
| `hkc_host_firewall_audit` | `false` | `true` makes Cilium log what its policies would drop instead of dropping it, for rolling the firewall out on an existing cluster. It applies to **every** Cilium policy, the pod rules included, so leave it `false` once the rules are confirmed |
| `hkc_net_metadata_cidrs` | `169.254.169.254/32`, `fd00:ec2::254/128`, `100.100.100.200/32` | Cloud metadata services no pod may reach, because they hand out the machine's credentials (`NET-4`). The first serves AWS, Azure, Google Cloud, OpenStack, Hetzner and most others; the second is AWS over IPv6; the third Alibaba Cloud. Tetragon records attempts to reach the same list |

## Namespaces

| Setting | Default | Why |
|---|---|---|
| `hkc_system_namespaces` | `[kube-system]` | RKE2's own namespace. Exempt from pod security, HKC's admission rules and the registry allowlist and left out of the network default deny because RKE2's CIS profile gives it network policies of its own; HKC limits its outgoing traffic separately (`NET-3`). Not meant to grow |
| `hkc_platform_namespaces` | `longhorn-system` while Longhorn is on, `hkc-logging` while a log destination is set, Rancher's namespaces while Rancher is on | Namespaces of platform components HKC installs. Exempt from HKC's workload and token rules and allowed to set a weaker pod security label; the network default deny and the registry allowlist still apply. Each is listed only while its component is on, so nobody can create a namespace of that name to escape the rules. If you set it yourself, keep HKC's entries |

## Node and kubelet

| Setting | Default | Why |
|---|---|---|
| `hkc_kubelet_pod_max_pids` | `4096` | Most processes one pod may run, so a fork bomb in one pod cannot exhaust the node (`NODE-7`). CIS asks for a limit and names no number; 4096 is far above normal use |
| `hkc_kubelet_image_gc_high` | `85` | When the image disk is this full (percent), the kubelet removes images no pod uses. Kubernetes' default, set explicitly so the audit can check it; images an upgrade replaced go this way (`UPD-4`) |
| `hkc_kubelet_image_gc_low` | `80` | ...down to this mark. No maximum image age: on a node without registry access, an image removed for age could not be pulled back |
| `hkc_tls_cipher_suites` | ECDHE with AES-GCM or ChaCha20, six suites | TLS 1.2 cipher suites for the kubelet: forward secrecy and authenticated encryption only, the list CIS recommends. RKE2's profile sets this for the API server but not the kubelet. TLS 1.3 suites are fixed by Go and need no setting (`CP-5`, `NODE-7`) |

## SSH

| Setting | Default | Why |
|---|---|---|
| `hkc_ssh_idle_timeout` | `900` | SSH sessions with no traffic for this many seconds are closed (NIS2 annex 11.6.2(e)). sshd checks every half of it, twice |
| `hkc_ssh_ciphers` | `chacha20-poly1305@openssh.com`, `aes256-gcm@openssh.com`, `aes128-gcm@openssh.com` | Authenticated encryption only; drops the CTR ciphers Leap Micro 6.2 still allows |
| `hkc_ssh_macs` | `hmac-sha2-512-etm@openssh.com`, `hmac-sha2-256-etm@openssh.com`, `umac-128-etm@openssh.com` | Encrypt-then-MAC with SHA-2; drops the SHA-1 MACs Leap Micro 6.2 still allows. Key exchange keeps the distribution's list, which already prefers post-quantum hybrids |

The rest of the SSH settings are fixed; see [Hardening](hardening.md#ssh).

## Sign-in (OIDC)

Without an issuer nothing changes and the audit reports sign-in (`IAM-1`) as
your responsibility. How-to: [Microsoft Entra ID](how-to/sign-in-with-entra-id.md),
[LDAP or Active Directory](how-to/sign-in-with-ldap.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_oidc_issuer_url` | `""` | Your OIDC identity provider's issuer, for example Microsoft Entra ID or Keycloak. People sign in with accounts you can disable and protect with MFA; Kubernetes cannot revoke a client certificate |
| `hkc_oidc_client_id` | `""` | The client (application) ID; the only audience the API server accepts in a token |
| `hkc_oidc_username_claim` | `email` | Which claim names the user |
| `hkc_oidc_groups_claim` | `groups` | Which claim lists the groups RBAC binds to |
| `hkc_oidc_prefix` | `"oidc:"` | Put in front of every user and group name from the provider, so nobody there can be called `system:masters` or another of Kubernetes' own names |
| `hkc_oidc_certificate_authority` | `""` (the node's trust store) | PEM certificate(s) to trust for the issuer's HTTPS, for a provider behind a private CA |

## Storage (Longhorn)

See [Storage](storage.md) for what HKC sets in Longhorn and why.

| Setting | Default | Why |
|---|---|---|
| `hkc_longhorn_enabled` | `true` | A cluster "ready to use" needs volumes. Set `false` if you bring other storage |
| `hkc_longhorn_crypto_key` | `""`; required while Longhorn is on | The LUKS key for every volume, at least 32 characters, from a vault. Keep a copy outside the cluster: backups of the volumes are encrypted with it and cannot be restored without it. Generate one with `openssl rand -base64 48` |
| `hkc_longhorn_replicas` | `3` | Copies of each volume, on different nodes. 3 needs three nodes with storage; use 1 on a single node |
| `hkc_longhorn_packages` | `open-iscsi`, `nfs-client`, `cryptsetup`, `device-mapper` | What Longhorn's data engine needs on the node, installed in the same snapshot as RKE2, so one reboot does both |
| `hkc_longhorn_version`, `hkc_longhorn_chart_sha256`, `hkc_longhorn_chart_url` | `1.13.1` and its checksum | **Pinned.** The chart, downloaded and checked by Ansible (`SC-4`) |

## Backups

See [Backup and restore](backup-and-restore.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_etcd_snapshot_schedule` | `"0 */6 * * *"` | etcd snapshots every 6 hours (`DR-1`). RKE2's default, every 12 hours with 5 kept, gives less than three days to notice a bad change |
| `hkc_etcd_snapshot_retention` | `28` | A week of snapshots on each server |
| `hkc_etcd_s3` | `{}` | Copies of the snapshots to your S3-compatible storage (`DR-2`). Keys: `endpoint`, `bucket`, `access_key`, `secret_key` and optionally `folder`, `region` (default `us-east-1`), `endpoint_ca` (PEM). Stored as the Secret `kube-system/hkc-etcd-s3`, not in RKE2's configuration file. Empty: the audit reports `DR-2` as yours |
| `hkc_longhorn_backup` | `{}` | Nightly backups of every volume to your S3-compatible storage (`DR-3`). Keys: `target` (`s3://bucket@region/`), `endpoint` (`https://...`), `access_key`, `secret_key`, `cidrs` (the endpoint's addresses, for the network rule) and optionally `port` (default 443) and `endpoint_ca` (PEM). Empty: the audit reports `DR-3` as yours |
| `hkc_longhorn_backup_schedule` | `"0 2 * * *"` | Every night at 02:00 |
| `hkc_longhorn_backup_retain` | `14` | Two weeks of backups kept |

## SELinux exceptions

The audit fails on any SELinux denial and on any pod SELinux does not
confine, except these published ones. Reasons: [The audit](the-audit.md#selinux-accepted-denials).

| Setting | Default | Why |
|---|---|---|
| `hkc_selinux_unconfined_allowed` | `kube-system/DaemonSet/cilium`, `kube-system/DaemonSet/tetragon`, `hkc-logging/DaemonSet/fluent-bit` | Pods that may run as `spc_t`, written as `namespace/Kind/owner`. The audit names each one it finds and fails on any other (`NODE-2`) |
| `hkc_selinux_known_denials` | One pattern: `iscsid` reading the metadata of Longhorn's dm-crypt devices | Denials the audit reports but does not fail on, each a gap in the distribution's policy with no effect, matched as narrowly as possible |

## Logging

See [Logging](logging.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_log_destination` | `{}` | One destination off the cluster for the API audit log, the journal, auditd, container logs and Tetragon's events (`LOG-3`). Keys: `type` (`syslog` or `otlp`), `host`, `port`, `cidrs` (the receiver's addresses, for the network rule) and optionally `ca`, `server_name`, `client_cert` and `client_key` and for `otlp` `headers` and `uri` (default `/v1/logs`). Credentials from a vault. Empty: no log sender and the audit reports `LOG-3` as yours |
| `hkc_log_buffer_limit` | `2G` | Most disk space on each node the buffer may use while the destination is down. Beyond it the oldest buffered records are dropped (`LOG-4`) |
| `hkc_log_syslog_max_size` | `65536` | Longest syslog message in bytes. RFC 5424's 2048 would cut most audit events that carry a request body |
| `hkc_log_chart_version`, `hkc_log_chart_sha256`, `hkc_log_chart_url` | `0.59.1` and its checksum | **Pinned.** Fluent Bit's chart |
| `hkc_log_image_repository`, `hkc_log_image_tag`, `hkc_log_image_digest` | `ghcr.io/fluent/fluent-bit`, `5.2.2`, its digest | **Pinned.** The image the chart names for this version, from GitHub's registry (the chart's default registry forwards to Docker Hub, with its pull limits), run by digest |

## Runtime detection (Tetragon)

See [Runtime detection](runtime-detection.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_tetragon_enabled` | `true` | Runtime detection on every node (`LOG-5`, `LOG-6`) |
| `hkc_tetragon_export_max_mb` | `50` | Size of `/var/log/tetragon/tetragon.log` before it rotates |
| `hkc_tetragon_export_backups` | `5` | Old files kept, so at most 300 MB on the node and a buffer for the log sender when it falls behind |
| `hkc_tetragon_version`, `hkc_tetragon_chart_sha256`, `hkc_tetragon_chart_url`, `hkc_tetragon_image_digest` | `1.8.0`, its checksum and image digest | **Pinned.** The chart and the agent image by digest |

## Updates and reboots (kured)

See [Updates and upgrades](updates-and-upgrades.md) and
[Setting the reboot window](how-to/set-the-reboot-window.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_kured_enabled` | `true` | Unattended updates need coordinated reboots; kured reboots one node at a time after draining it (`UPD-2`) |
| `hkc_kured_period` | `"1h"` | How often kured looks for a node that needs a reboot |
| `hkc_kured_start_time` | `"0:00"` | Start of the reboot window, in UTC |
| `hkc_kured_end_time` | `"23:59"` | End of the reboot window, in UTC. Set both to your maintenance window |
| `hkc_kured_reboot_days` | `[]` (every day) | Days reboots may happen, for example `["sa", "su"]` |
| `hkc_kured_chart_version`, `hkc_kured_chart_sha256`, `hkc_kured_chart_url`, `hkc_kured_image_tag` | `6.1.0`, its checksum, kured 1.23.0 by digest | **Pinned.** |

## Supply chain

See [Supply chain](supply-chain.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_image_registries` | What HKC's own components outside `kube-system` use: `docker.io/longhornio/`, `ghcr.io/fluent/`, `ghcr.io/sigstore/policy-controller/`, `mirror.gcr.io/aquasec/`, `docker.io/rancher/`, each while its component is on | The registry allowlist (`SC-1`): outside `kube-system`, every image must start with one of these prefixes or one in the extra list. Not meant to be overridden; add yours to the extra list |
| `hkc_image_registries_extra` | `[]` | Your registries, as full prefixes ending in `/`: `registry.example.com/team/`, never `registry.example.com`. A separate list, so adding one does not mean copying HKC's |
| `hkc_registry_fqdns` | Docker Hub and its download hosts, `ghcr.io` and its download host, `mirror.gcr.io`, `quay.io` | Host names the signature checker and the scanner may reach on port 443, to fetch images and signatures. Cilium matches them in DNS answers; `*` stands for one DNS label or part of it |
| `hkc_registry_fqdns_extra` | `[]` | The hosts of your registries, including the hosts they redirect downloads to |
| `hkc_policy_controller_enabled` | `true` | Image signature checks (`SC-2`). Checks nothing until you label a namespace and write a policy |
| `hkc_image_signature_policies` | `[]` | Your ClusterImagePolicies, as a list of `{name, spec}`; `spec` is policy-controller's `v1beta1` ClusterImagePolicy unchanged. Example in [Supply chain](supply-chain.md#image-signatures) |
| `hkc_policy_controller_replicas` | 1 on a single node, 2 otherwise | Two webhook replicas keep admission working while one node drains; a disruption budget on a single replica would block every drain |
| `hkc_policy_controller_fqdns` | `tuf-repo-cdn.sigstore.dev`, `rekor.sigstore.dev` | Sigstore's trust root and transparency log (the public instance); policy-controller stops at start if it cannot load the trust root |
| `hkc_policy_controller_cleanup_image`, `hkc_policy_controller_cleanup_digest` | `cgr.dev/chainguard/kubectl` by digest | **Pinned.** The chart's post-delete hook, which otherwise uses a floating tag. It runs only when the chart is removed |
| `hkc_policy_controller_chart_version`, `..._chart_sha256`, `..._chart_url` | `0.10.8` and its checksum | **Pinned.** |
| `hkc_trivy_enabled` | `true` | Vulnerability scanning of running images (`SC-5`); counts in the audit report, never enforced |
| `hkc_trivy_concurrent_scans` | `3` | Scan jobs at the same time; each may use up to 500 MB of memory |
| `hkc_trivy_exclude_namespaces` | `[]` (scan every namespace) | Namespaces or glob patterns not scanned. Each scan downloads its image into the scan job, so a node with little disk can leave namespaces out |
| `hkc_trivy_chart_version`, `..._chart_sha256`, `..._chart_url`, `hkc_trivy_operator_image_tag`, `hkc_trivy_image_tag` | `0.39.0`, operator 0.37.0, Trivy 0.77.0, by digest | **Pinned.** The chart pins only tags, so HKC adds the digests |

## The audit and kube-bench

See [The audit](the-audit.md).

| Setting | Default | Why |
|---|---|---|
| `hkc_audit_report_dir` | `hkc-audit` in the folder you run the playbook from | Where the reports are written on your machine |
| `hkc_audit_enforce_kube_bench` | `true` | kube-bench failures that are not a published exception fail the audit |
| `hkc_version` | `"0.1.0"` | Written into every report, so a report says which HKC produced it |
| `hkc_kube_bench_version`, `hkc_kube_bench_sha256`, `hkc_kube_bench_url` | `0.17.0` and its checksum | **Pinned.** kube-bench publishes no signatures, so the checksum is the verification |
| `hkc_kube_bench_benchmark` | `rke2-cis-1.9` | The newest RKE2 benchmark kube-bench has. The CIS references in the framework mapping are for this benchmark; the lint fails if the two differ |
| `hkc_kube_bench_exceptions` | `5.1.3` for the storage version migrator's built-in role | Failures HKC publishes as exceptions, with the reason. An exception covers a failure only if every non-compliant finding matches its patterns, so anything new still fails |
| `hkc_kube_bench_exceptions_longhorn`, `..._policy_controller`, `..._trivy`, `..._rancher` | Their own `5.1.3` and `5.1.6` findings | Added while that component is on |

## Rancher (optional)

See [The Rancher add-on](rancher.md) before you switch it on.

| Setting | Default | Why |
|---|---|---|
| `hkc_rancher_enabled` | `false` | A large component with its own security history, so only those who want it get it |
| `hkc_rancher_hostname` | `""`; required while on | The DNS name people reach Rancher at. The certificate is for this name, Traefik routes only this name to Rancher and it also locks Rancher's server URL |
| `hkc_rancher_tls` | `{}`; required while on | The certificate Traefik serves for that name, from a vault: `cert` (with intermediates), `key` and `ca` only for a private CA. Your PKI decides lifetime and revocation; no cert-manager |
| `hkc_rancher_bootstrap_password` | `""`; required while on | Password of Rancher's first administrator, `admin`, at least 12 characters, from a vault. Stored as a Secret, never in the chart's values; Rancher uses it only while it has no users. Change it at the first sign-in |
| `hkc_rancher_source_cidrs` | `hkc_admin_cidrs` | Networks that may reach Rancher's pages through the ingress. A load balancer in front of the nodes must keep the client's address, or list its own addresses here |
| `hkc_rancher_replicas` | 3, or the number of nodes if fewer | Rancher recommends three; with the chart's disruption budget a drain never takes the last ready replica |
| `hkc_rancher_namespaces` | `cattle-system`, `cattle-fleet-system`, `cattle-fleet-local-system` at `baseline`; `cattle-turtles-system`, `cattle-capi-system`, `cattle-impersonation-system` at `restricted` | Rancher's namespaces and the pod security level each runs at. Not a setting to tune: it follows what Rancher's pods need, read from its charts |
| `hkc_rancher_kube_below` | `"1.38"` | The first Kubernetes minor version the pinned Rancher chart refuses (its `kubeVersion`). With Rancher on, the role refuses an `hkc_rke2_minor` at or above it, so an upgrade cannot break Rancher. Raise it together with `hkc_rancher_version` |
| `hkc_rancher_version`, `hkc_rancher_chart_sha256`, `hkc_rancher_chart_url`, `hkc_rancher_image_digest`, `hkc_rancher_assets_image_tag`, `hkc_rancher_shell_image_tag`, `hkc_rancher_audit_image_tag` | `2.16.0` with its checksum and image digests | **Pinned.** 2.16.0 is a known risk; see [Rancher](rancher.md#known-risks) |

## Variables for `remove_node`

Not defaults: you pass these on the command line. See
[Adding and removing a node](how-to/add-or-remove-a-node.md).

| Variable | Why |
|---|---|
| `hkc_remove_node` | The inventory name of the node to remove. Required |
| `hkc_remove_node_unreachable` | `true` for a machine that is already gone: the drain and stop are skipped |
| `hkc_remove_node_name` | The node's name in Kubernetes (`kubectl get nodes`). Required with `hkc_remove_node_unreachable`, because a machine that is gone cannot be asked for it |

## Derived values

[`roles/hkc/vars/main.yml`](../roles/hkc/vars/main.yml) computes each host's
role (`server` or `agent`), the first server and the list of nodes from the
inventory. They are not settings. [`roles/hkc/vars/frameworks.yml`](../roles/hkc/vars/frameworks.yml)
holds the framework mapping the audit uses; see
[Compliance](compliance/controls.md).
