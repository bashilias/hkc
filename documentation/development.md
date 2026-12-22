# For developers

How the repository is laid out, how to lint and test and the rules a change
follows.

## Layout

| Path | What |
|---|---|
| `roles/hkc/defaults/main.yml` | Every setting, with a short comment. The [configuration reference](configuration.md) explains each |
| `roles/hkc/vars/` | Values derived from the inventory (`main.yml`) and the framework mapping (`frameworks.yml`); not settings |
| `roles/hkc/tasks/` | `main.yml` runs `node.yml` (checks), `host.yml`, `rke2.yml` (install, configure, upgrade), then storage, logging, Tetragon, updates, supply chain and Rancher. `audit.yml`, `remove-node.yml`, `upgrade.yml` and `upgrade-finish.yml` are included where needed |
| `roles/hkc/templates/` | RKE2's configuration, the manifests HKC puts in RKE2's manifests folder and the audit's check script `hkc-checks.sh.j2` |
| `roles/hkc/files/` | Rancher's RPM signing key and the audit's summary scripts |
| `playbooks/` | `site.yml`, `audit.yml`, `remove_node.yml` |
| `tests/vm/` | The VM test and the scripts it runs on the nodes |
| `tests/Containerfile` | The tools container: everything lint and the VM test need, from openSUSE packages |
| `tools/` | The lint, the signing-key check, the framework mapping check, the container wrapper |
| `documentation/` | These pages |
| `.cache/` | VM images and logs. Never committed |

## Tools

Everything runs in a container, so the host needs only podman and KVM:

```sh
tools/in-container.sh tools/lint.sh
```

`tools/in-container.sh` builds the container from `tests/Containerfile` and
runs the command in it with the repository mounted, SELinux labelling off for
that container (so it can read your files without relabelling them) and
with `/dev/kvm` and the host network for the VM test. It is meant for a
developer's machine, not for shared hosts.

`tools/lint.sh` runs, in order: yamllint (strict), ShellCheck on the tools
and test scripts, ShellCheck on the audit's check script rendered for a server
and an agent, with and without OIDC and Rancher, zizmor on the workflow,
`tools/check-keys.sh` (vendored keys match their pinned fingerprints),
`tools/check-frameworks.py` (below) and ansible-lint with the production
profile. The pipeline runs the same.

## The VM test

```sh
tools/in-container.sh tests/vm/run.sh
```

It finds the newest Leap Micro 6.2 image, downloads it once into `.cache/vm/`
and checks its signature (the openSUSE Project Signing Key) and checksum on
every run; boots fresh VMs with QEMU and KVM; runs `site.yml` twice (the
second run must change nothing); runs the audit; and then every check in
`tests/vm/`. The [testing guide](testing-guide.md) walks through the same
checks by hand.

| Variable | Default | What it does |
|---|---|---|
| `HKC_SERVERS` | 1 | Number of servers |
| `HKC_AGENTS` | 0 | Number of agents |
| `HKC_VM_MEMORY` | 6144 for one node, 4608 per node otherwise | Memory in MiB: one number for every VM, or one per node in order, comma-separated (servers, then agents), for example `5120,4096,4096,2560`. Give the first server the most; below about 5 GB it stalled in tests |
| `HKC_KEEP_VM` | 0 | `1` keeps the VMs running after the test, also after a failure, until you stop the container |
| `HKC_SSH_PORT` | 2222 | Moves the forwarded ports (SSH and the next ports for the API, kubelet, HTTP, HTTPS, OIDC and S3). Two runs side by side need ports at least 10 apart and separate working trees |

```sh
HKC_SERVERS=3 HKC_AGENTS=1 tools/in-container.sh tests/vm/run.sh
```

boots one VM per node on a private network (`192.168.76.0/24`) and runs
every test against it, including the restore across three servers and kured
reboots with an application that must keep answering. Four nodes need about
18 GB of memory, more than GitHub's standard runner has, so the pipeline runs
a single node (on every change and nightly) and the multi-node layout runs on
a developer's machine.

A full run takes 15 to 35 minutes. While developing, keep the VMs and rerun
only what changed; the collection is linked to the working tree, so edits
apply at once:

```sh
HKC_KEEP_VM=1 tools/in-container.sh tests/vm/run.sh > .cache/vm-run.log 2>&1 &
# once the log says "VMs kept":
tools/in-container.sh bash -c 'export ANSIBLE_COLLECTIONS_PATH=.cache/vm/collections;
  ansible-playbook -i .cache/vm/inventory.ini playbooks/site.yml'
ssh -i .cache/vm/id_ed25519 -p 2222 hkc-admin@127.0.0.1
```

A change is done only when a full run on new VMs passes: only that proves the
first and the second run. Logs are in `.cache/vm/`: `serial-node<N>.log`
(console), `run1.log` and `run2.log` (Ansible), `audit/` (reports).

Shortcuts that are fine for the test VMs only: SSH host keys are not checked
(the VMs are new every run and reachable on 127.0.0.1 only), the test user
has passwordless sudo and there is no Secure Boot.

## Rules for a change

- **Every setting has a documented reason.** A new or changed setting comes
  with its reason in the [configuration reference](configuration.md) or the
  page of its component, in the same change. Something left out on purpose is
  documented too, with why.
- **Every control has a check.** A change that adds a setting also adds what
  proves it: a check in `roles/hkc/templates/hkc-checks.sh.j2`, which names
  the controls it proves, or a test in `tests/vm/`. A check only reads, proves
  the effect where it can and prints what it found when it fails.
- **The mapping follows the controls.** A new control goes into the
  [control catalogue](compliance/controls.md) and into
  `roles/hkc/vars/frameworks.yml` in the same change, with `{}` if no
  framework reference fits. `tools/check-frameworks.py` fails when the two
  list different controls, when a check names a control without a mapping,
  when a reference has the wrong form, or when the CIS numbers are for
  another benchmark than kube-bench runs.
- **Upstream stays unmodified.** No forks, no patched packages, no changed
  charts beyond their values. Install from the projects' signed sources.
- **Pin and verify every download**: a version and a checksum or signature.
  Vendored keys have their fingerprint pinned and checked.
- **A second run changes nothing.** Every task is idempotent.
- **Mark what you did not verify.** Don't build on it.
- **Ask before** widening the scope, adding a component or relaxing a
  control: open an issue first.
