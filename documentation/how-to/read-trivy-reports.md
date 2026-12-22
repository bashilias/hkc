# Reading Trivy reports

Trivy Operator scans the images of running workloads and writes a
`VulnerabilityReport` next to each workload, in the workload's namespace.
Reports are refreshed every 24 hours. Findings never fail the HKC audit; they
are there for you to act on.

## Where to look

All reports, with counts per severity:

```sh
kubectl get vulnerabilityreports -A -o wide
```

The reports of one namespace:

```sh
kubectl -n team-a get vulnerabilityreports
```

Report names follow the workload, for example
`replicaset-app-5d8f7c9b6-app` for container `app` of a Deployment's
ReplicaSet.

One report in full, with every finding:

```sh
kubectl -n team-a get vulnerabilityreport <name> -o yaml
```

Each entry under `report.vulnerabilities` names the `vulnerabilityID` (a CVE
or similar), the affected `resource` (package), the `installedVersion`, the
`fixedVersion` if there is one, the `severity` and a `primaryLink` with
details. `report.summary` has the counts.

Only the critical and high findings of every report:

```sh
kubectl get vulnerabilityreports -A -o json | jq -r '
  .items[] | .metadata.namespace as $ns | .metadata.name as $n
  | .report.vulnerabilities[]
  | select(.severity == "CRITICAL" or .severity == "HIGH")
  | [$ns, $n, .severity, .vulnerabilityID, .resource, .installedVersion, (.fixedVersion // "")]
  | @tsv'
```

## In the audit report

On servers, the audit report has a `vulnerabilities` section: the number of
reports and the findings per namespace and severity (`critical`, `high`,
`medium`, `low`, `unknown`). Use it to follow trends; use the reports above
for detail.

## What to do with findings

- **A fixed version exists**: update the image (rebuild on a newer base, or
  take the vendor's newer release) and deploy it.
- **No fix yet**: judge whether the vulnerable code is reachable in your
  application. Record the decision; watch for a fix.
- **Findings in `kube-system`** come with RKE2's own images and Tetragon's.
  They are fixed by RKE2 patch releases, which arrive with the nightly update,
  and by HKC releases that raise Tetragon's version.
- **Findings in HKC's other components** (Longhorn, Fluent Bit,
  policy-controller, Trivy itself): wait for an HKC release, or raise the
  version and checksum in your inventory yourself after reading the
  component's release notes.

## When a workload has no report

- Scanning takes a while after a workload starts: up to three scan jobs run
  at once (`hkc_trivy_concurrent_scans`). The VM test allows 15 minutes.
- Its namespace may be excluded (`hkc_trivy_exclude_namespaces`).
- The scan job could not pull the image. Look at the jobs and the operator:

  ```sh
  kubectl -n trivy-system get jobs,pods
  kubectl -n trivy-system logs deploy/trivy-operator --tail=50
  ```

  A private registry needs its host in `hkc_registry_fqdns_extra` (the scan
  jobs may only reach listed hosts) and, for credentials, a pull secret in
  `trivy-system` listed in the chart's `privateRegistryScanSecretsNames`. HKC
  does not set that chart value; you would need to add it yourself.
