# Signing in with LDAP or Active Directory

Kubernetes cannot talk to LDAP or Active Directory directly. Its API server
understands OIDC tokens (and certificates), nothing else. So to let people
sign in with their directory account, you put an OIDC provider in front of
the directory: it checks the password against LDAP and hands Kubernetes a
token.

**HKC does not install that provider.** This page is a guide to the shape of
the setup, not a tested recipe. Two common choices:

| | Keycloak | Dex |
|---|---|---|
| What it is | A full identity and access management server | A small OIDC provider that federates other identity sources |
| LDAP / AD | User federation with LDAP or Active Directory, group mapping | LDAP connector, with user and group searches |
| MFA | Built in (one-time codes, WebAuthn) | Not itself; relies on the upstream source |
| Fits when | You want MFA, a login page and user management in one place | You want something minimal and already have MFA elsewhere |

## Where to run it

Outside the cluster it signs people in to, for example on a separate VM or
an existing platform. If the provider runs on the same cluster and that
cluster breaks, nobody can sign in to fix it (the break-glass kubeconfig on
the servers still works). If you do run it in-cluster, it must meet HKC's
rules like any workload and it needs its own network rules to reach your
directory.

Either way it must:

- serve HTTPS with a certificate the API server trusts (a public CA, or set
  `hkc_oidc_certificate_authority` to your CA's PEM);
- be reachable from the servers, which fetch its signing keys;
- talk to your directory over LDAPS (636) or StartTLS, never plain LDAP.

## The steps, in outline

1. **Connect the provider to the directory.** In Keycloak: a user federation
   of type LDAP, with a group mapper so directory groups become Keycloak
   groups. In Dex: an `ldap` connector with a `userSearch` and a
   `groupSearch`. Use a read-only service account for the bind.
2. **Create a client for Kubernetes.** A public client (no secret) with the
   redirect URI of your sign-in plugin, for example `http://localhost:8000`
   for `kubelogin`. Make sure the ID token contains the user name and a
   `groups` claim. In Keycloak that takes a "Group Membership" mapper on the
   client with "Full group path" switched off, so groups are plain names.
3. **Configure HKC**:

   ```yaml
   hkc_oidc_issuer_url: "https://sso.example.com/realms/infra"   # Keycloak
   # hkc_oidc_issuer_url: "https://dex.example.com"              # Dex
   hkc_oidc_client_id: "kubernetes"
   hkc_oidc_username_claim: preferred_username   # or email
   hkc_oidc_groups_claim: groups
   # hkc_oidc_certificate_authority: "{{ lookup('file', 'sso-ca.pem') }}"
   ```

   The issuer URL must match the `iss` claim of the tokens exactly.
4. **Bind groups** with RBAC, as `oidc:<group name>`:

   ```yaml
   apiVersion: rbac.authorization.k8s.io/v1
   kind: ClusterRoleBinding
   metadata: {name: platform-admins}
   subjects:
     - kind: Group
       name: "oidc:k8s-platform-admins"
       apiGroup: rbac.authorization.k8s.io
   roleRef:
     kind: ClusterRole
     name: cluster-admin
     apiGroup: rbac.authorization.k8s.io
   ```

5. **Sign in** with a plugin such as `kubelogin`, the same way as in the
   [Entra ID guide](sign-in-with-entra-id.md#4-sign-in-from-a-laptop), with
   your provider's issuer and client ID. Check with `kubectl auth whoami`.

## Things to get right

- **The prefix.** HKC gives users and groups the prefix `oidc:`, so a
  directory group called `system:masters` cannot become Kubernetes' own.
- **Group names are strings.** Renaming a group in the directory silently
  breaks its bindings. Agree on stable names.
- **MFA** is your provider's to enforce (`IAM-2`); Kubernetes cannot.
- **Leavers.** A disabled directory account cannot sign in again, but a token
  already issued stays valid until it expires. Keep token lifetimes short in
  the provider.
