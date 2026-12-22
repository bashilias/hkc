# What HKC is

HKC, the Hardened Kubernetes Cluster, is an Ansible collection
(`bashilias.hkc`) with one role, `hkc`. You point it at freshly installed
openSUSE Leap Micro machines, run one playbook and get an RKE2 Kubernetes
cluster that is hardened, ready for workloads and comes with an audit that
proves the hardening.

It is not a Kubernetes distribution of its own. Every component is installed
unmodified from its upstream project: RKE2, Cilium, Traefik, Longhorn,
Tetragon, Fluent Bit, kured, Sigstore's policy-controller, Trivy Operator and,
if you ask for it, Rancher. HKC is the configuration, the policies and the
tests around them.

> HKC is in beta. Read the [testing guide](testing-guide.md) and the
> [versions page](versions.md) before you rely on it for anything that
> matters.

## What HKC adds

The upstream projects are good. What they don't give you together is:

1. **One tested combination.** Operating system, Kubernetes, network,
   storage, logging and policy, chosen for you and tested together.
2. **Hardening that still works.** The strictest settings under which that
   whole combination runs, with every exception written down. That includes
   everything RKE2's own hardening guide leaves to you: the host, an audit
   policy that actually records something, network rules for namespaces you
   create later, log shipping, image admission and backups off the cluster.
3. **Proof.** One command audits the running cluster, writes a
   machine-readable report per node, maps every check to CIS, NIS2, BSI and
   ISO 27001 references and fails if a control is not met.

## What "opinionated" means here

HKC makes the choices for you. There is one network plugin, one storage
system, one ingress controller, one way to write admission rules. There are
no switches to pick a different one.

That is deliberate. Every option is a combination someone has to test and an
untested combination is where hardening quietly breaks. Fewer choices mean
HKC can test what it ships.

In exchange, every choice has a written reason. The short reasons are in
[Components](components.md); every setting and its reason is in the
[configuration reference](configuration.md) and [Hardening, setting by
setting](hardening.md). If you disagree with a choice, you can at least see
why it was made.

What you *do* set are the things only you know: which networks your
administrators connect from, your identity provider, your backup storage,
your log receiver, the key that encrypts your volumes.

## What "hardened" means here

"Hardened" is easy to claim and hard to check, so HKC defines it as a claim
you can test. A freshly built cluster counts as hardened when all four of
these hold:

1. **Every control is implemented, or listed as an exception with its
   reason.** The controls are numbered (`NODE-2`, `NET-2`, ...) in the
   [control catalogue](compliance/controls.md), each tied to the standard
   that asks for it.
2. **The audit passes.** One command checks every control that software can
   check, on the running cluster.
3. **It passes the reference benchmarks, with published exceptions.** The
   CIS Kubernetes Benchmark as kube-bench applies it to RKE2 and the
   Kubernetes Pod Security Standard `restricted` for workloads.
4. **It is still usable.** An ordinary application with a volume, a service
   and an HTTPS ingress deploys without any exception.

"Hardened" does not mean unbreakable, certified, or compliant on its own. HKC
gives evidence for the technical controls. NIS2 or ISO 27001 also need
organisational measures no software delivers; see
[Your part as the operator](operator-responsibilities.md).

## Who it is for

- Platform and operations engineers who need a secure cluster and don't want
  to assemble and harden one by hand.
- Managed service providers and teams that build the same cluster many
  times and want each one to be the same.
- Organisations that must show evidence: for NIS2, ISO 27001, or customers
  who ask about CIS.

HKC assumes you know Kubernetes and Ansible. It does not hide Kubernetes from
you.

## What it does not do

These are out of scope on purpose:

- **Fork or patch** RKE2, Rancher, Cilium, Longhorn or anything else. Users
  get upstream security fixes directly and one maintainer could not keep
  forks current.
- **Ship an installer image** or a distribution of its own.
- **Create the machines.** HKC starts from Leap Micro nodes you can reach
  over SSH. Bare metal, a hypervisor or a cloud: that part is yours.
- **Managed Kubernetes** such as EKS, AKS or GKE.
- **Offer alternative components.** See "opinionated" above.
- **Secure your applications** or run your organisation's processes.
- **Formal certification.**
- **Air-gapped installs.** The nodes need to reach package repositories,
  GitHub releases and image registries.
- **IPv6 and dual-stack clusters**, for now. NIS2 asks for a plan towards
  current network protocols (annex 6.7.2(j) of Implementing Regulation
  2024/2690); HKC will revisit this when it adds dual-stack support.

## The principles behind it

These guided every decision and they are a fair test for a contribution:

1. **Build on top, never fork.** HKC is configuration, policy and tests.
2. **One opinionated stack.** A choice HKC does not offer is a combination it
   does not have to test.
3. **Secure by default, exceptions on purpose.** Relaxing a rule is explicit,
   per namespace and visible in the audit.
4. **Every control has a check.** A setting nobody verifies will silently
   stop working.
5. **Every choice has a written reason**, including what was considered and
   left out.
6. **Usable or it does not count.** A control that breaks the stack is not
   shipped until the stack works with it.
7. **Idempotent.** Running the role again changes nothing on a healthy
   cluster and repairs a drifted one.
8. **Simple, secure, easy to maintain**, small enough for one maintainer.
   When two ways meet a requirement, take the one with fewer components and
   less code of HKC's own.
