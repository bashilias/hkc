# Why was my image rejected?

Three things on an HKC cluster can stop an image from running. The error
message tells you which one, so start by finding it.

## Find the message

`kubectl apply` of a Pod prints the refusal directly. For a Deployment,
StatefulSet or Job, the controller creates the pods, so the refusal is in the
events:

```sh
kubectl -n <ns> get events --sort-by=.lastTimestamp
kubectl -n <ns> describe replicaset <name>
```

## 1. Registry not approved

```text
admission webhook ... denied the request: ValidatingAdmissionPolicy 'hkc-image-registries'
... HKC: images must come from an approved registry (SC-1); not approved:
docker.io/library/nginx:1.27. Add the registry to hkc_image_registries_extra.
```

The message names the refused images, written out in full. Note how short
names expand: `nginx` is `docker.io/library/nginx`, `bitnami/redis` is
`docker.io/bitnami/redis`.

**Fix:** add the registry path, ending in `/`, to your inventory and run
`site.yml`:

```yaml
hkc_image_registries_extra:
  - docker.io/bitnami/
  - registry.example.com/team-a/
```

Be as narrow as you can: `docker.io/bitnami/` admits only Bitnami's images,
`docker.io/` would admit all of Docker Hub. The check applies in every
namespace except `kube-system` and no label lifts it. It also applies when
someone changes a running pod's image or adds a debug container.

## 2. Signature missing or not trusted

Only in namespaces labelled `policy.sigstore.dev/include=true`. The message
comes from policy-controller's webhook (`policy.sigstore.dev`) and says, for
example, that no matching signatures were found, or that no policy matches
the image.

```sh
kubectl get namespace <ns> --show-labels    # is it labelled?
kubectl get clusterimagepolicies            # which policies exist?
```

**Fix**, depending on the cause:

- **No policy matches the image**: every image in a labelled namespace must
  match a policy's `images` glob. Add a policy in
  `hkc_image_signature_policies` ([Supply chain](../supply-chain.md#image-signatures)).
- **The signature does not verify**: the image is unsigned, signed by another
  identity or key than the policy names, or signed for another digest. Check
  with `cosign verify` on your machine against the same identity or key.
- **policy-controller cannot reach the registry or Sigstore**: its network
  rule allows only listed host names. Add your registry's hosts, including
  the hosts it redirects downloads to, to `hkc_registry_fqdns_extra`. Its
  log: `kubectl -n cosign-system logs deploy/policy-controller-webhook`.
- **The webhook is down**: with `failurePolicy: Fail`, pods in labelled
  namespaces are refused while it is not running.

## 3. Not an image problem: another HKC rule

If the message starts with `HKC:` but does not mention `SC-1`, the image was
fine and the pod broke another rule, for example `WL-3` (no read-only root
file system), `WL-4` (no resource requests or limits) or `IAM-6` (the default
service account's token). Pod security messages start with
`violates PodSecurity "restricted:latest"`. See
[Deploying workloads](../deploying-workloads.md).

## Admitted, but it doesn't start

`ErrImagePull` or `ImagePullBackOff` after admission is not HKC refusing it:
the node could not pull the image (wrong name, private registry without a
pull secret, rate limits). `kubectl -n <ns> describe pod <pod>` shows why.
