# The Rancher add-on

Rancher can run on an HKC cluster as a management UI for that cluster itself.
It is **off by default** (`hkc_rancher_enabled`): Rancher is a large component
with its own security history, so only those who want it get it.

> **Not yet run on a real cluster.** The settings below were researched
> against the Rancher chart 2.16.0, Rancher's source at `v2.16.0` and SUSE's
> v2.16 security pages. The [testing guide](testing-guide.md#rancher) lists
> what still needs to be checked by hand.

## Switching it on

```yaml
hkc_rancher_enabled: true
hkc_rancher_hostname: rancher.example.org
hkc_rancher_tls:
  cert: "{{ vault_rancher_cert }}"     # with intermediates
  key: "{{ vault_rancher_key }}"
  # ca: only for a private CA
hkc_rancher_bootstrap_password: "{{ vault_rancher_bootstrap_password }}"
```

The certificate and password are checked on the servers only, so these vault
variables may live in `group_vars/hkc_servers`.

Point `rancher.example.org` at your nodes (or the load balancer in front of
them), sign in as `admin` with the bootstrap password and change it.

## What HKC sets

| Setting | Value | Why | Control |
|---|---|---|---|
| `hkc_rancher_hostname` | Required, a DNS name | The name the certificate is for and the only name Traefik routes to Rancher. Also passed as Rancher's server URL, so its links point there and nobody can change it through Rancher's API | `NET-6` |
| `hkc_rancher_tls` | Required: `cert`, `key`, optionally `ca`, from a vault | Your PKI or ACME client decides lifetime and revocation; HKC only places the result, as the Secret `cattle-system/tls-rancher-ingress`. The chart's other certificate sources need cert-manager, one more component HKC does not install | `NET-6` |
| `hkc_rancher_bootstrap_password` | Required, at least 12 characters, from a vault | Stored as `cattle-system/bootstrap-secret` before the chart is applied, never in the chart's values (which sit on the node's disk and unencrypted in etcd). Without it Rancher generates a password and prints it in its log, which the log sender would ship. Rancher uses it only while it has no users | `SEC-3`, `IAM-3` |
| `hkc_rancher_source_cidrs` | `hkc_admin_cidrs` | A Traefik IP allowlist on Rancher's ingress: a management page answers only on the administration networks and `/version` and `/rancherversion` are hidden from everyone else, as SUSE's best practices ask. A load balancer in front of the nodes must keep the client's address, or list its own | `NET-9` |
| `hkc_rancher_replicas` | 3, or the number of nodes if fewer | Rancher's recommendation is three. With the chart's disruption budget, kured's drain never takes the last ready replica | `UPD-2` |
| The chart | 2.16.0, checksum pinned, handed to RKE2 inline on the servers | 2.16.0 is the only stable chart whose `kubeVersion` admits Kubernetes 1.37. No provenance file is published, so the checksum is the only verification | `SC-4` |
| `hkc_rancher_kube_below` | `"1.38"` | The chart refuses Kubernetes 1.38, so the role refuses an `hkc_rke2_minor` of 1.38 or higher while Rancher is on. Raise it together with `hkc_rancher_version` | `UPD-3` |
| Images the chart names | `rancher-server`, `rancher-assets`, `shell` and `mirrored-bci-micro`, by digest; `docker.io/rancher/` is added to the registry allowlist | The digest decides what runs | `SC-3`, `SC-1` |
| Namespaces | `baseline` pod security for `cattle-system`, `cattle-fleet-system`, `cattle-fleet-local-system`; `restricted` for `cattle-turtles-system`, `cattle-capi-system`, `cattle-impersonation-system`. All six are platform namespaces while Rancher is on, created by the role before the chart | Read from the charts: Rancher runs as root with no security context, the webhook and Helm operation pods keep their capabilities, Fleet sets no seccomp profile. Each passes `baseline`, none `restricted`. Not `privileged` and no SELinux exception: nothing asks for host access | `WL-1`, `WL-2` |
| Network rules `hkc-rancher`, `hkc-rancher-ingress` | Rancher's pods accept the local node (probes), the API server and other nodes (`remote-node`, for the webhooks and Rancher's extension API on 6666) and each other and connect only to the API server and each other; Traefik reaches Rancher on port 80 | Used as a UI for its own cluster, Rancher needs only the API server. Without outside access nothing can phone home, whatever Rancher's settings say | `NET-2`, `NET-3` |
| Telemetry, SUSE registration | No setting | Both are Prime-only features; the community build has them off. The network rule is the guarantee | `NET-3` |
| `useBundledSystemChart` | `true` | Rancher uses the chart repositories in its own image instead of cloning `git.rancher.io`, which would send the installation's ID | `NET-3` |
| `CATTLE_UI_OFFLINE_PREFERRED` | `true` | The browser loads the UI from Rancher, not from `releases.rancher.com` | `NET-3` |
| `CATTLE_IMPORTED_CLUSTER_VERSION_MANAGEMENT` | `false` | Rancher never upgrades RKE2; upgrades stay with the role | `UPD-3` |
| Settings as environment variables | | Rancher marks them as set by the environment and refuses changes through its API, so a Rancher administrator cannot turn them back | |
| Rancher's audit log | On, level 0, written by a sidecar to its standard output | Rancher changes its own objects with its service account, so the Kubernetes audit log shows Rancher, not the person. Level 0 records who, what and when without bodies; the log sender takes it with the container logs | `LOG-1` |

The role writes the chart on every server and stores the Secrets and
namespaces from the first server only. It waits for Rancher and its webhook to
roll out and, if they do not, fails with the chart job's log, the pods, the
events and Rancher's log.

## Known risks

Accepted by the maintainer and published so nobody mistakes them for
oversights:

- **Rancher 2.16.0 lacks the fixes for three Fleet vulnerabilities**
  (CVE-2026-144836 to CVE-2026-144838, fixed in 2.16.1 on 16 December 2026;
  2.16.1 is a Prime release and not in the community chart). The first is
  the serious one: a Rancher user without privileges can become
  administrator of the cluster Rancher runs on. Until a community release
  with the fix exists, give Rancher accounts only to people you would trust
  as cluster administrators. The other two concern GitRepo bundle paths and
  a registered cluster's status; Fleet reaches nothing outside the cluster,
  which narrows them but does not remove them. Details:
  [SUSE's CVE list](https://documentation.suse.com/cloudnative/rancher-manager/v2.16/en/security/cves.html).
- **Every Rancher administrator is a cluster administrator.** The chart binds
  Rancher's service account to `cluster-admin`; this is how Rancher is built.
  Sign in through an identity provider; the audit reports `operator` while
  only Rancher's local accounts exist (`rancher-sign-in`).
- **Baseline, not restricted, pod security** for `cattle-system`,
  `cattle-fleet-system` and `cattle-fleet-local-system`. Rancher's pods
  cannot run under `restricted` and the chart has no values to change that.
- **Rancher's other images by tag.** The images Rancher installs by itself
  later (webhook, Fleet, Turtles, the Cluster API controller) come from
  Rancher's own settings, by tag, not digest. A published `SC-3` exception.
- **Long-lived token Secrets.** Platform namespaces skip HKC's token rule,
  because Rancher creates long-lived token Secrets for its peer tunnel and
  impersonation accounts. Fleet's local agent also registers with such a
  Secret, in `fleet-local` and in a namespace named `cluster-fleet-local-…`
  whose name is not known in advance. So while Rancher is on, the token rule
  itself lets these Secrets through in `fleet-local` and in any namespace
  whose name starts with `cluster-fleet-local-`. The trade-off: whoever may
  create a namespace with such a name can mint a long-lived token there.
  Creating namespaces is an administrator's right; keep it that way.
- **Webhook ports open to the nodes' host network.** See the network rule
  above and [Network traffic](network-traffic.md#webhooks-and-other-nodes).

Things to know before you rely on it:

- **An identity provider outside the cluster needs its own network rule.**
  Add a `CiliumNetworkPolicy` for the `cattle-system` pods that allows its
  address on 443; HKC does not add one.
- **`hkc_ingress_cidrs` must allow the people using Rancher.** An empty list
  closes ports 80 and 443 on the nodes and Rancher with them; the role
  refuses that combination.

## Audit checks

On servers, while Rancher is on: `rancher-running`,
`rancher-serves-operator-cert` (the certificate Traefik serves for the host
name is yours and valid for 30 more days), `rancher-requires-sign-in`
(Rancher's API answers 401 without a session), `rancher-nothing-leaves`,
`rancher-pod-security`, `rancher-upgrades-with-role`, `rancher-sign-in`
(`operator` until an identity provider is on) and `rancher-audit-log`. The
kube-bench exceptions for Rancher are on [The audit](the-audit.md#kube-bench-exceptions)
page.

## Switching it off

`hkc_rancher_enabled: false` on an existing cluster stops HKC from managing
Rancher; it does not remove it. Rancher's namespaces then lose their platform
exemption, so its pods would no longer be admitted. Remove Rancher with
Rancher's own procedure **first**, then switch it off.

## Not included

Provisioning or importing other clusters, Fleet GitOps, Rancher's monitoring,
backup and other apps, UI extensions, Rancher Prime, air-gapped installs and
the webhook's client certificate.
