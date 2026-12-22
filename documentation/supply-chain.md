# Supply chain

Three layers decide which images run on an HKC cluster:

1. **A registry allowlist**: images only from registries you approved.
2. **Signature checks**, per namespace you choose: images must be signed by
   an identity you trust.
3. **Vulnerability scanning**: Trivy Operator reports known vulnerabilities in
   every running image.

And everything HKC downloads itself (RKE2, charts, kube-bench) is pinned by
version and verified by checksum or signature.

When an image is refused, [Why was my image rejected?](how-to/why-was-my-image-rejected.md)
tells you which layer did it and what to do.

## What HKC downloads and how it is verified

| What | Verified by | Control |
|---|---|---|
| RKE2 and its SELinux policy | Rancher's signed RPM repository: package and metadata signatures, the key vendored and fingerprint-checked | `SC-4` |
| Charts for Longhorn, Tetragon, Fluent Bit, kured, policy-controller, Trivy Operator and Rancher | Version and SHA-256 pinned in the defaults; downloaded by Ansible and handed to RKE2 inline, so the cluster contacts no chart repository | `SC-4` |
| The images those charts run | Pinned by digest where HKC sets them | `SC-3` |
| kube-bench | Version and SHA-256 pinned | `SC-4` |
| Cilium, Traefik and the rest of RKE2's own components | Come with the RKE2 release | `SC-4` |

A pinned version only changes when the defaults change. The full list is on
the [Versions](versions.md) page.

## The registry allowlist

A `ValidatingAdmissionPolicy`, `hkc-image-registries`, so no extra component
runs.

| Setting | Value | Why | Control |
|---|---|---|---|
| Where it applies | Every namespace except `kube-system`, platform namespaces included; no exception label | RKE2's own images in `kube-system` come with RKE2 and are updated with it. A label to lift the rule would let anyone who may label a namespace run any image | `SC-1` |
| What it checks | Containers, init containers and ephemeral containers: when a pod is created, when an image of a pod is changed and when a debug container is added | A pod's image can be changed after creation (`kubectl set image pod/...`) and `kubectl debug` adds a container through a subresource; both would get around a check at creation only. A plain update that leaves the images alone is not checked, so pods from before a registry was removed can still be labelled and deleted | `SC-1` |
| Image names | Compared in the full form the container runtime uses: `nginx` is `docker.io/library/nginx`, `longhornio/x` is `docker.io/longhornio/x`, `index.docker.io/` is `docker.io/`. The first path segment is a registry only if it contains a dot or a colon or is `localhost` | The same rule as Kubernetes' image references, so a short name cannot slip past a prefix | `SC-1` |
| `hkc_image_registries` | `docker.io/longhornio/` (while Longhorn is on), `ghcr.io/fluent/` (while logs are sent), `ghcr.io/sigstore/policy-controller/` and `mirror.gcr.io/aquasec/` (while those are on), `docker.io/rancher/` (while Rancher is on) | Exactly what HKC's own components outside `kube-system` run | `SC-1` |
| `hkc_image_registries_extra` | Empty | Your registries. A separate list, so adding one does not mean copying HKC's | `SC-1` |
| Prefixes | Must end in `/`; the role stops otherwise | `docker.io` would also admit `docker.io.evil.example/...`; `docker.io/longhornio` would admit `docker.io/longhornio-fake/` | `SC-1` |

The refusal starts with `HKC:` and names the refused images. The audit checks
that the policy's binding denies (`image-registry-allowlist`). The VM test
tries an unlisted registry, a short name (Docker Hub's library), a look-alike
prefix, an init container, an image change on a running pod and a debug
container; all are refused and a listed image is admitted.

## Image signatures

Sigstore's policy-controller runs in `cosign-system`. It is on by default
(`hkc_policy_controller_enabled`) but with no policy and no namespace
labelled, so it checks nothing until you choose.

**Switching it on for a namespace:** label it
`policy.sigstore.dev/include=true`. From then on every image in it must match
a policy in `hkc_image_signature_policies` and verify against it; an image no
policy matches is refused. Labelling namespaces needs the right to update
namespaces, which ordinary namespace users should not have.

```yaml
hkc_image_signature_policies:
  - name: our-images
    spec:
      images:
        - glob: "registry.example.com/team/**"
      authorities:
        - keyless:
            url: https://fulcio.sigstore.dev
            identities:
              - issuer: https://token.actions.githubusercontent.com
                subjectRegExp: "^https://github[.]com/example/app/[.]github/workflows/release[.]yaml@refs/tags/v.*$"
        # or a key:  - key: {data: "-----BEGIN PUBLIC KEY-----\n..."}
```

`spec` is policy-controller's `ClusterImagePolicy` (`policy.sigstore.dev/v1beta1`)
unchanged. The role writes the policies after the webhook runs and checks
them with a server-side dry run (retried for a few minutes while the webhook
starts), so a policy the webhook refuses stops the playbook instead of failing
quietly.

| Setting | Value | Why | Control |
|---|---|---|---|
| The chart | 0.10.8 (policy-controller 0.13.1), checksum pinned | Every download is pinned and verified | `SC-4` |
| The webhook image | The chart's own image, by digest | The same bytes run on every node, whatever happens to the tag | `SC-3` |
| The cleanup job's image | `cgr.dev/chainguard/kubectl` by digest, instead of the chart's floating `latest-dev`; made to meet the workload rules | It runs only when the chart is removed; pinned and admissible, so removal works once its registry is allowed | `SC-3` |
| Replicas | 1 on a single node, 2 otherwise (`hkc_policy_controller_replicas`); a disruption budget only with 2 | The webhook refuses pods in labelled namespaces while it is down. A budget of one on a single replica would block every node drain | |
| Security context | Non-root user and group 65532, read-only root, no privilege escalation, all capabilities dropped, `RuntimeDefault` seccomp | The namespace is an ordinary one under pod security `restricted` and HKC's workload rules, not a platform namespace | `WL-1`, `WL-3`, `WL-4` |
| Network rule `hkc-policy-controller` | In: the API server, other nodes (`remote-node`, see [Network traffic](network-traffic.md#webhooks-and-other-nodes)) and the local kubelet. Out: the API server; DNS; port 443 to the registry host names, `tuf-repo-cdn.sigstore.dev` and `rekor.sigstore.dev` | Signatures are stored next to the images, so the checker must reach the registries. At start it loads Sigstore's trust root from `tuf-repo-cdn.sigstore.dev` and stops if it cannot. Signatures with an embedded transparency-log proof verify offline; for others it asks `rekor.sigstore.dev` | `NET-2` |

Known, from upstream: the chart's cluster role lets the webhook read any
Secret by name (for image pull secrets) and update custom resource
definitions. HKC does not change the chart.

The audit lists the labelled namespaces and the policies
(`image-signatures`); it reports `operator` while no namespace is labelled.
The VM test labels a namespace, adds a policy for policy-controller's own
keyless identity and checks that policy-controller's image is admitted and
an image without that signature is refused, while the same image is admitted
in an unlabelled namespace.

## Host names for registries

The signature checker and the scanner fetch images and signatures from
registries whose addresses change, so their network rules allow host names
(Cilium's `toFQDNs`) instead of addresses. Cilium learns the addresses from
the DNS answers it proxies. In a pattern, `*` stands for one DNS label or
part of it.

| Entry (`hkc_registry_fqdns`) | Why |
|---|---|
| `*.docker.io`, `*.docker.com`, `docker-images-prod.*.r2.cloudflarestorage.com` | Docker Hub and the content networks it redirects downloads to. Longhorn and RKE2's images, which Trivy scans |
| `ghcr.io`, `pkg-containers.githubusercontent.com` | GitHub's registry and its download host: policy-controller's and Fluent Bit's images and signatures |
| `mirror.gcr.io` | Trivy's images and vulnerability database |
| `quay.io`, `*.quay.io` | Tetragon's images (scanned) and their download hosts |

Add the hosts of your own registries, including the hosts they redirect to,
in `hkc_registry_fqdns_extra`. A host missing here shows as a failed signature
check (a refused pod) or a failed scan job.

## Vulnerability scanning: Trivy Operator

Trivy Operator runs in `trivy-system`, on by default (`hkc_trivy_enabled`).
It scans the images of running workloads in every namespace, `kube-system`
included and writes a `VulnerabilityReport` next to each workload. The audit
report on the servers counts the findings per namespace and severity;
findings never fail the audit. How to read them:
[Reading Trivy reports](how-to/read-trivy-reports.md).

| Setting | Value | Why | Control |
|---|---|---|---|
| The chart | 0.39.0 (operator 0.37.0, Trivy 0.77.0), checksum pinned | Every download is pinned and verified | `SC-4` |
| Images | `mirror.gcr.io/aquasec/trivy-operator` and `mirror.gcr.io/aquasec/trivy`, each with tag and digest | The chart pins only tags | `SC-3` |
| Scanners | Vulnerabilities only; secret, SBOM, configuration, RBAC, infrastructure and compliance scanners off | Configuration and benchmark checks are the audit's job and the infrastructure scanner would mount host folders, which pod security `restricted` forbids | `SC-5`, `EVD-5` |
| Built-in Trivy server | On, database on an `emptyDir` | One server keeps the vulnerability database and the scan jobs ask it. Without it every scan job downloads the whole database. The database is a cache, so it needs no volume | `SC-5` |
| Access to all Secrets | Off (`accessGlobalSecretsAndServiceAccount: false`) | The chart's default gives the operator create, get and update on every Secret in the cluster. Without it, it reads Secrets only in `trivy-system`; images behind a pull secret need that secret listed in the chart's `privateRegistryScanSecretsNames` | `SEC-6`, `IAM-4` |
| Scan jobs at once | 3 (`hkc_trivy_concurrent_scans`) | Each scan job may use 500 MB of memory | `NODE-7` |
| `hkc_trivy_exclude_namespaces` | Empty: every namespace is scanned | Each scan job downloads the image it scans into its own `emptyDir`, so a node with little disk can leave namespaces out | `SC-5`, `NODE-7` |
| Security contexts | Non-root (65534), read-only root, no privilege escalation, all capabilities dropped, `RuntimeDefault` seccomp; requests and a limit for the operator | The scan jobs pass pod security `restricted` and HKC's workload rules like any pod | `WL-1`, `WL-3`, `WL-4` |
| Reports | Kept 24 hours, then the workload is scanned again | Reports stay current with the database | `SC-5` |
| Network rules `hkc-trivy`, `hkc-trivy-operator` | Within `trivy-system` and from the local kubelet; out to DNS and port 443 of the registry host names; only the operator may reach the API server | The scan jobs pull the images they scan; the server and jobs mount no token | `NET-2` |

What Trivy downloads:

| What | From | When |
|---|---|---|
| Vulnerability database (`trivy-db`, about 154 MB compressed) | `mirror.gcr.io/aquasec/trivy-db` | The server at start, then about once a day when a new copy is due |
| Java database (`trivy-java-db`) | `mirror.gcr.io/aquasec/trivy-java-db` | By a scan job, only when an image contains Java archives |
| The images being scanned | Their own registries | Each scan |

## Switching a component off

`hkc_policy_controller_enabled: false` and `hkc_trivy_enabled: false` stop
the role from installing them; on an existing cluster they leave the
components running. To remove one, delete its `HelmChart` in `kube-system`
and its file in RKE2's manifests folder
(`/var/lib/rancher/rke2/server/manifests/`) on every server.
Policy-controller's chart then runs a cleanup job from
`cgr.dev/chainguard/kubectl`: add `cgr.dev/chainguard/` to
`hkc_image_registries_extra` first, or the job is refused.

The same applies to Tetragon, Longhorn and kured: switching them off stops
HKC from managing them, it does not remove them. Only the log sender is
removed when its setting is emptied.
