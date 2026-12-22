# Signing in with Microsoft Entra ID

> **Not yet tested against a real Entra tenant.** HKC's sign-in is tested with
> a small test issuer in the VM test. The Entra-specific steps below follow
> Microsoft's and Kubernetes' documentation as the maintainer understands it;
> check each against your tenant and please report what differs.

This guide sets up the API server so people sign in with their Entra ID
account and maps Entra groups to Kubernetes permissions. HKC configures the
API server side; the app registration in Entra and the tool on people's
laptops are yours.

## How it fits together

1. A person runs `kubectl`. A plugin opens the browser and signs them in at
   Entra ID (with MFA, if your Conditional Access asks for it).
2. Entra returns an ID token: a signed JWT with the person's identity and
   groups.
3. `kubectl` sends that token to the API server, which checks the signature
   against Entra's published keys, the issuer and the audience and reads the
   user name and groups from it.
4. RBAC decides what that user and those groups may do.

HKC writes the API server's side through Kubernetes' structured
authentication configuration (`/etc/rancher/rke2/hkc-authentication.yaml`).
The API server re-reads that file when it changes, so no restart is needed.

## 1. Register an application in Entra ID

In the Entra admin center, under **App registrations**, create a new
registration, for example `hkc-production`:

- **Supported account types**: accounts in this organisational directory only.
- **Redirect URI**: platform **Mobile and desktop applications** (a public
  client: `kubectl` cannot keep a secret), with the address your sign-in
  plugin listens on. For the common `kubelogin` plugin that is
  `http://localhost:8000` (it also tries `http://localhost:18000`).
- Note the **Application (client) ID** and the **Directory (tenant) ID**.

Then, under **Token configuration**:

- **Add groups claim**: choose **Security groups** (or **Groups assigned to
  the application**, see "More than 200 groups" below). Entra puts the groups'
  **object IDs** (GUIDs) in the `groups` claim, not their names.
- If you want the `email` claim (HKC's default user name claim), add it as an
  **optional claim** on the ID token. It is only present for users who have a
  mail address.

## 2. Configure HKC

In your inventory, with the IDs from step 1:

```yaml
hkc_oidc_issuer_url: "https://login.microsoftonline.com/<tenant-id>/v2.0"
hkc_oidc_client_id: "<application-client-id>"
hkc_oidc_username_claim: email        # see below
hkc_oidc_groups_claim: groups
# hkc_oidc_prefix: "oidc:"            # the default
```

Run `site.yml`. The issuer URL must match the `iss` claim in the tokens
exactly, including `/v2.0` and without a trailing slash. The audience the API
server accepts is the client ID. The servers fetch Entra's signing keys from
`login.microsoftonline.com` over HTTPS; HKC does not limit the nodes' own
outgoing traffic, but your network must allow it.

**Which claim for the user name?**

| Claim | What it holds | Consider |
|---|---|---|
| `email` (default) | The user's mail address | Missing for users without a mailbox; then sign-in fails for them. Kubernetes may also insist on an `email_verified` claim for this claim, which Entra does not send by default: **unverified**, test it first |
| `preferred_username` | Usually the user principal name (UPN) | Readable, but it can change when someone's UPN changes |
| `oid` | The user's object ID | Never changes and is unique, but bindings then name GUIDs |

Whatever you pick, Kubernetes sees the user as `oidc:<value>` and the groups
as `oidc:<group-object-id>`. The prefix means nobody in Entra can pose as one
of Kubernetes' own names such as `system:masters`.

## 3. Map groups to permissions

Bind Entra groups, by object ID and with the prefix, to Kubernetes roles.
Prefer namespaced bindings:

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: {name: team-a-edit, namespace: team-a}
subjects:
  - kind: Group
    name: "oidc:3f2a9c1e-0000-0000-0000-000000000000"   # Entra group "Team A"
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: edit
  apiGroup: rbac.authorization.k8s.io
```

For cluster administrators, a `ClusterRoleBinding` to `cluster-admin` for one
small group. Write the group's display name in a comment next to its ID; the
token only carries the ID.

## 4. Sign in from a laptop

One common way is the `kubelogin` plugin (`kubectl oidc-login`), installed for
example with `krew install oidc-login`. A kubeconfig user entry then looks
like this:

```yaml
users:
  - name: entra
    user:
      exec:
        apiVersion: client.authentication.k8s.io/v1
        command: kubectl
        args:
          - oidc-login
          - get-token
          - --oidc-issuer-url=https://login.microsoftonline.com/<tenant-id>/v2.0
          - --oidc-client-id=<application-client-id>
          - --oidc-extra-scope=email
          - --oidc-extra-scope=profile
```

Check who the API server thinks you are:

```sh
kubectl auth whoami
```

You should see `oidc:<your user name>` and your groups as `oidc:<object id>`.
After that, the audit's `oidc-sign-in` check passes instead of reporting
`operator`.

## More than 200 groups

A token has limited room. When a user is a member of more than 200 groups,
Entra leaves the `groups` claim out of the token and puts a pointer to
Microsoft Graph in its place (the "groups overage" claim). The API server does
not call Graph, so for such a user Kubernetes sees **no groups at all** and
group bindings stop working for them, without an error.

Ways around it:

- In the groups claim, choose **Groups assigned to the application** and
  assign only the groups that matter for the cluster to the app (in
  **Enterprise applications**). Then the token carries just those. Group
  assignment to applications may need an Entra ID P1 licence.
- Or bind those users directly by user name.

## Multi-factor authentication

Kubernetes cannot enforce MFA (`IAM-2`); Entra can. Create a Conditional
Access policy that requires MFA for this app registration. The audit always
reports `mfa-at-sign-in` as yours.

## The break-glass account

The certificate-based admin kubeconfig RKE2 writes
(`/etc/rancher/rke2/rke2.yaml` on the servers) keeps working when Entra is
down. Keep it for emergencies; every use shows in the API audit log.

## If it does not work

- **401 Unauthorized**: the issuer URL differs from the token's `iss`
  (look for `/v2.0` and a trailing slash), or the token's `aud` is not the
  client ID. Decode the token (it is a JWT) and compare.
- **Signed in, but forbidden**: look at `kubectl auth whoami`. No groups?
  See "More than 200 groups", or the groups claim is not configured.
- **The API server's view**: on a server,
  `journalctl -u rke2-server` and the API server's container log mention
  authentication errors.
