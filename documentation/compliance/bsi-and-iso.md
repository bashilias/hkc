# BSI IT-Grundschutz and ISO 27001

> A working mapping, not a certification. The ISO 27001 references are
> indicative only. See the note on the [Compliance](README.md) page.

## BSI IT-Grundschutz

The BSI modules **APP.4.4 Kubernetes** and **SYS.1.6 Containerisierung**
(Edition 2023) are the only European standard written for Kubernetes. HKC
uses only requirement numbers it read in the module text, each assigned to
the controls whose requirement it states.

| BSI requirement | HKC controls |
|---|---|
| APP.4.4.A3 Identity and authorisation management | `NODE-5`, `CP-2`, `CP-3`, `IAM-1`, `IAM-3`, `IAM-4`, `IAM-5` |
| APP.4.4.A5 Backup | `DR-1`, `DR-2`, `DR-3`, `DR-5` |
| APP.4.4.A7 Separation of networks | `NODE-9`, `CP-6`, `NET-2`, `NET-3`, `NET-7`, `NET-8` |
| APP.4.4.A8 Protecting configuration files | `NODE-6`, `CP-9` |
| APP.4.4.A9 Service accounts | `IAM-6` |
| APP.4.4.A13 Automated configuration audit | `EVD-1`, `EVD-2`, `EVD-5` |
| APP.4.4.A18 Micro-segmentation | `NET-2` |
| APP.4.4.A19 High availability | `DR-6` |
| APP.4.4.A20 Encrypted storage | `NODE-13`, `SEC-8` |
| SYS.1.6.A5 Separation of administration and access networks | `NODE-9`, `NODE-10`, `CP-6` |
| SYS.1.6.A6 Trusted images | `SC-1`, `SC-3` |
| SYS.1.6.A7 Logging | `LOG-3` |
| SYS.1.6.A8 Secure storage of access credentials | `SEC-3`, `SEC-6` |
| SYS.1.6.A12 Distribution of trusted images | `SC-2` |
| SYS.1.6.A15 Resource limits | `NODE-7`, `WL-4` |
| SYS.1.6.A17 Running containers without privileges | `NODE-2`, `WL-1`, `WL-2`, `WL-6` |
| SYS.1.6.A21 Extended security policies | `NODE-2`, `NODE-8` |
| SYS.1.6.A23 Immutable containers | `WL-3` |
| SYS.1.6.A24 Host-based attack detection | `LOG-5`, `LOG-6` |

The requirement titles above are short English paraphrases of the German
originals.

Requirements the modules ask for that no HKC control delivers: APP.4.4.A4
(kernel isolation, given by the kernel), A10 (automation processes), A12
(infrastructure applications such as registries), A17 (node attestation);
SYS.1.6.A13 and A14 (release and update of your own images), A20 (versioned
configuration) and A22 (container snapshots for forensics).

## ISO/IEC 27001:2022 Annex A

ISO 27001 asks for an information security management system; its Annex A
lists 93 controls. HKC assigns an Annex A control only where its own control's
purpose clearly matches the Annex A title. **This is indicative**: it shows
where the audit report can serve as evidence in your ISMS. It does not say
that any Annex A control is met. The standard itself is paywalled and was not
read; only the control numbers and titles were compared, against a public
list.

| Annex A control | HKC controls |
|---|---|
| A.5.15 Access control | `CP-3`, `IAM-5` |
| A.5.16 Identity management | `IAM-1` |
| A.5.17 Authentication information | `IAM-7` |
| A.5.18 Access rights | `IAM-8` |
| A.5.36 Compliance with policies, rules and standards | `EVD-1`, `EVD-2`, `EVD-5` |
| A.8.2 Privileged access rights | `IAM-3`, `IAM-4` |
| A.8.3 Information access restriction | `SEC-5`, `SEC-6` |
| A.8.5 Secure authentication | `NODE-10`, `CP-2`, `IAM-1`, `IAM-2`, `NET-9` |
| A.8.6 Capacity management | `WL-4` |
| A.8.8 Management of technical vulnerabilities | `SC-5`, `UPD-2` |
| A.8.9 Configuration management | `NODE-1` to `NODE-10`, `NODE-12`, `CP-1` to `CP-4`, `CP-8`, `CP-9` |
| A.8.13 Information backup | `DR-1` to `DR-4` |
| A.8.14 Redundancy | `DR-6` |
| A.8.15 Logging | `LOG-1` to `LOG-4` |
| A.8.16 Monitoring activities | `LOG-5`, `LOG-6` |
| A.8.17 Clock synchronisation | `NODE-11` |
| A.8.19 Installation of software on operational systems | `NODE-1`, `SC-1`, `SC-2`, `SC-4` |
| A.8.20 Networks security | `NODE-9`, `CP-6`, `NET-1` |
| A.8.22 Segregation of networks | `CP-6`, `SEC-2`, `NET-2`, `NET-3`, `NET-8` |
| A.8.24 Use of cryptography | `NODE-13`, `CP-5`, `CP-7`, `SEC-1`, `SEC-3`, `SEC-4`, `SEC-8`, `NET-5`, `NET-6` |
| A.8.32 Change management | `UPD-3` |

Controls with no reference in any framework: `CP-10` (FIPS, a published
exception), `UPD-5`, `EVD-3`, `EVD-4` and `EVD-6`.
