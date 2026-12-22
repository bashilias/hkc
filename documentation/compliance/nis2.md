# NIS2 mapping

> A working mapping, not legal advice and not a certification. It needs a
> review by someone qualified before anyone relies on it in an audit. See the
> note on the [Compliance](README.md) page.

## Sources

| Text | What it is |
|---|---|
| Directive (EU) 2022/2555 (NIS2), Article 21(2) | The ten measures, (a) to (j), every essential and important entity must take |
| Implementing Regulation (EU) 2024/2690, annex | The technical detail of those measures. Read from the official text of the EU Publications Office |

The implementing regulation applies directly to DNS providers, TLD
registries, cloud computing, data centre and content delivery providers,
managed service and managed security service providers, online market
places, search engines, social networks and trust service providers. For
managed service providers the technical annex sections are direct duties, not
only something their customers ask about. Other entities get their detail
from national law; the annex is still the most concrete EU reference, so HKC
maps to it. Whether a national transposition (for example the Dutch
Cyberbeveiligingswet) adds requirements has not been checked.

## Who delivers what

- **HKC**: the role sets it and the audit checks it.
- **Shared**: HKC provides the mechanism; you supply something (a log
  receiver, backup storage, an identity provider) or run the process.
- **Yours**: policies, people and processes. No cluster can deliver these.

## Mapping

| NIS2 21(2) | Annex section | What it asks, in short | HKC controls | Who |
|---|---|---|---|---|
| (a) | 1.1 Security policy, 1.2 Roles | Written policy, named responsibilities | | Yours |
| (a) | 2.1 Risk management | Risk assessment and treatment | HKC's [security model](../security-model.md) as input | Yours |
| (a) | 2.2 Compliance monitoring | Check regularly that measures are met | `EVD-1`, `EVD-2` | Shared |
| (a) | 2.3 Independent review | Independent review of security | | Yours |
| (b) | 3.1 Incident handling policy | Incident process | | Yours |
| (b) | 3.2 Monitoring and logging | Log access, privileged actions, configuration changes and security tools; review logs; protect and keep them; synchronised time | `LOG-1` to `LOG-6`, `NODE-11` | Shared: you supply the receiver and review |
| (b) | 3.3 to 3.6 Reporting, assessment, response, review | Incident process | `LOG-6` detections feed it | Yours |
| (c) | 4.1 Continuity and recovery plan | A plan with recovery objectives | `DR-5` (rebuild from the inventory) | Yours |
| (c) | 4.2 Backup and redundancy | Complete backups off-site, access-controlled, restores tested, partial redundancy | `DR-1` to `DR-6` | Shared: you supply off-site storage |
| (c) | 4.3 Crisis management | Crisis process | | Yours |
| (d) | 5.1 Supply chain policy | Supplier requirements and checks | `SC-1` to `SC-4` for images and downloads | Shared |
| (d) | 5.2 Directory of suppliers | A list of suppliers | `SC-6` (the [component list](../versions.md)) covers HKC's part | Shared |
| (e) | 6.1 Acquisition of ICT products | Security requirements when buying | | Yours |
| (e) | 6.2 Secure development | Secure development life cycle | `SC-4` for HKC itself | HKC for HKC; yours for your apps |
| (e) | 6.3 Configuration management | Secure configurations, enforced and reviewed | `CP-1`, the `NODE` and `CP` controls, `DR-5`, `EVD-1` (detects drift) | HKC |
| (e) | 6.4 Change management | Changes go through a process | `UPD-3` (a documented upgrade run) | Shared |
| (e) | 6.5 Security testing | Test security regularly | `EVD-1`, `NET-8`, `DR-4`, the VM test | Shared: penetration tests are yours |
| (e) | 6.6 Patch management | Patch in reasonable time from trusted, verified sources | `UPD-1` to `UPD-4`, `NODE-1` (rollback), `SC-4` | Shared: you test in your own test environment |
| (e) | 6.7 Network security | Block what is not needed, control admin access, trusted channels | `NODE-9`, `NODE-10`, `NODE-12`, `CP-5`, `CP-6`, `NET-5`, `NET-6`, `NET-9` | HKC |
| (e) | 6.8 Network segmentation | Zones, restricted traffic between them | `NET-1` to `NET-4`, `NET-7`, `CP-6`, `SEC-2` | HKC |
| (e) | 6.9 Malicious and unauthorised software | Protection against malware | `SC-1`, `SC-2`, `WL-1`, `NODE-1`, `NODE-2`; runtime detection (`LOG-5`) helps | HKC |
| (e) | 6.10 Vulnerability handling and disclosure | Find, fix and disclose vulnerabilities | `SC-5` (scanning running images), `SC-7` (reports about HKC) | Shared |
| (f) | 7 Effectiveness assessment | Assess whether measures work | `EVD-1`, `EVD-2`, `EVD-5` | Shared |
| (g) | 8.1, 8.2 Hygiene and training | Awareness and training | | Yours |
| (h) | 9 Cryptography | Policy on algorithms, data at rest and in transit, key management | `CP-5`, `CP-7`, `SEC-1`, `SEC-3`, `SEC-4`, `SEC-8`, `NET-5`, `NET-6`, `NODE-13`; FIPS (`CP-10`) is a published exception | Shared: the policy is yours |
| (i) | 10.1 to 10.4 Human resources security | Screening, leavers, discipline | | Yours |
| (i) | 11.1 Access control policy | Policy | | Yours |
| (i) | 11.2 Access rights | Least privilege, reviews | `IAM-4`, `IAM-5`, `IAM-8` | Shared |
| (i) | 11.3 Privileged accounts | Strong authentication, separate admin accounts, reviewed | `IAM-2`, `IAM-3` (break-glass), `IAM-4`, `NODE-10` | Shared |
| (i) | 11.4 Administration systems | Admin systems separated and used only for administration | `CP-6`, `NODE-10`, `NET-9` | Shared |
| (i) | 11.5 Identification | Unique identities, no shared accounts | `IAM-1` | Shared: identities live in your identity provider |
| (i) | 11.6 Authentication | Strength fits the asset, lockout, session timeout | `IAM-1`, `IAM-7` | Shared: lockout and timeouts are your identity provider's |
| (j) | 11.7 Multi-factor authentication | MFA where appropriate | `IAM-2` | Yours (identity provider) |
| (i) | 12.1 to 12.3, 12.5 Asset classification and handling | Classify and handle assets | | Yours |
| (i) | 12.4 Asset inventory | An inventory of assets | `SC-6`, `IAM-8`, the audit report | Shared |
| (a) | 13.1 to 13.3 Utilities and physical protection | Power, environment, physical access | `NODE-13` (disk encryption) limits the damage of a stolen disk | Yours |

## In the audit report

The report uses the rows HKC or both of you deliver. Left out on purpose: the
rows only you deliver (3.3 to 3.6, 4.1 and 13), because a passing check would
read as evidence for a process HKC does not run; and `CP-10`, a published
exception. The report's NIS2 references, by annex section:

| Annex | Controls with that reference |
|---|---|
| 2.2 | `EVD-1`, `EVD-2` |
| 3.2 | `NODE-11`, `LOG-1` to `LOG-6` |
| 4.2 | `DR-1` to `DR-6` |
| 5.1 | `SC-1` to `SC-4` |
| 5.2 | `SC-6` |
| 6.2 | `SC-4` |
| 6.3 | `NODE-1` to `NODE-13`, `CP-1` to `CP-9`, `DR-5`, `EVD-1` |
| 6.4 | `UPD-3` |
| 6.5 | `NET-8`, `DR-4`, `EVD-1` |
| 6.6 | `NODE-1`, `SC-4`, `UPD-1` to `UPD-4` |
| 6.7 | `NODE-9`, `NODE-10`, `NODE-12`, `CP-5`, `CP-6`, `NET-5`, `NET-6`, `NET-9` |
| 6.8 | `CP-6`, `SEC-2`, `NET-1` to `NET-4`, `NET-7` |
| 6.9 | `NODE-1`, `NODE-2`, `WL-1`, `SC-1`, `SC-2` |
| 6.10 | `SC-5`, `SC-7` |
| 7 | `EVD-1`, `EVD-2`, `EVD-5` |
| 9 | `NODE-13`, `CP-5`, `CP-7`, `SEC-1`, `SEC-3`, `SEC-4`, `SEC-8`, `NET-5`, `NET-6` |
| 11.2 | `IAM-4`, `IAM-5`, `IAM-8` |
| 11.3 | `NODE-10`, `IAM-2`, `IAM-3`, `IAM-4` |
| 11.4 | `NODE-10`, `CP-6`, `NET-9` |
| 11.5 | `IAM-1` |
| 11.6 | `IAM-1`, `IAM-7` |
| 11.7 | `IAM-2` |
| 12.4 | `IAM-8`, `SC-6` |

## What this shows

- **HKC alone meets only configuration management (6.3), network security
  (6.7), segmentation (6.8) and protection against malicious software (6.9).**
  Everything else is shared or yours. That is expected: NIS2 regulates
  organisations, not software.
- **CIS covers a small part.** CIS settings feed 6.3, 6.7, 6.8 and parts of 9
  and 11. Logging, backups, restore tests, supply chain and evidence come from
  HKC controls CIS does not ask for.

## Gaps the mapping found and what was done

| Annex | Gap | Decision |
|---|---|---|
| 4.2 | No control said the control plane survives the loss of a server | Control `DR-6`: three servers by default; fewer is allowed for tests and reported |
| 6.10 | No published way to report a vulnerability in HKC itself | Control `SC-7` and [SECURITY.md](../../SECURITY.md) |
| 6.7 | Transition to current network protocols (IPv6) is not addressed | Out of scope for now; to revisit with dual-stack support |
| 3.2 | Logging should record when logs are stopped or changed | The audit policy records changes to the log sender's chart. An alert when the sender stops is yours to set up at the receiver |
