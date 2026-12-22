# Compliance

Many people who run a hardened cluster need to show it to someone: an auditor,
a customer, a regulator. HKC helps with the technical part. Its audit report
lists, for every check, which requirements of four frameworks it gives
evidence for.

> **Please read this first.** These pages are a **working mapping**, written
> from the official texts by the maintainer. They are **not legal advice** and
> **not a certification**. Nobody qualified has reviewed them yet. The ISO
> 27001 references are **indicative** only. A passing audit shows that HKC's
> technical controls are in place on your nodes; it does not show that your
> organisation complies with anything.

| Page | What it covers |
|---|---|
| [Control catalogue](controls.md) | Every HKC control, its status (built in, shared with you, or yours) and what proves it |
| [CIS mapping](cis.md) | The CIS Kubernetes Benchmark items, as kube-bench numbers them for RKE2 and the HKC controls behind them |
| [NIS2 mapping](nis2.md) | The security measures of the NIS2 implementing regulation and who delivers each: HKC, you, or both |
| [BSI and ISO 27001](bsi-and-iso.md) | BSI IT-Grundschutz (APP.4.4, SYS.1.6) and ISO/IEC 27001:2022 Annex A, briefly |

## How the mapping works

- Each HKC control has an ID such as `NET-2`. Every audit check names the
  controls it proves.
- The file `roles/hkc/vars/frameworks.yml` maps each control to its
  references in NIS2, CIS, BSI and ISO 27001. It is the single source of
  truth; these pages are drawn from it.
- In the report, each check lists the references of its controls and a
  summary per framework says how many requirements this node gives evidence
  for and how many pass, fail or are yours. See
  [The audit](../the-audit.md#framework-references).
- The lint fails when the mapping and the [catalogue](controls.md) disagree,
  when a check names a control without a mapping, when a reference has the
  wrong form, or when the CIS numbers are for another benchmark than the one
  kube-bench runs.

## Why CIS and NIS2 are different things

- **CIS** says how to configure Kubernetes: which flag, which file mode. It is
  a technical benchmark and tools such as kube-bench check it.
- **NIS2** is EU law. It says what an organisation must achieve: handle
  incidents, keep backups, control access. It names no product and no setting,
  and asks for measures that follow "the state of the art".

So a NIS2 view of a Kubernetes cluster is a mapping: for each measure, which
HKC controls help deliver it and what stays with you. Most NIS2 measures are
organisational; a cluster can only carry part of them.
