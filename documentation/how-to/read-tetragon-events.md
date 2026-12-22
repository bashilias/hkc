# Reading Tetragon events

Tetragon writes one JSON line per event to `/var/log/tetragon/tetragon.log`
on each node and the log sender ships those lines to your receiver. Most of
the time you read them there. This page shows how to look at them on the
cluster itself and what HKC's rules produce. What Tetragon watches and why,
is on [Runtime detection](../runtime-detection.md).

## Live, with `tetra`

Each Tetragon pod (label `app.kubernetes.io/name=tetragon`, container
`tetragon`, in `kube-system`) contains the `tetra` command. It shows the
events of **its own node** only, so first find the pod on the node you care
about:

```sh
kubectl -n kube-system get pods -l app.kubernetes.io/name=tetragon -o wide
```

Then stream events in a readable form:

```sh
kubectl -n kube-system exec -it <tetragon-pod> -c tetragon -- tetra getevents -o compact
```

`tetra getevents` has filters, for example by pod or process; run
`tetra getevents --help` in the pod for the options of the version you run
(the exact flags were not checked for Tetragon 1.8.0).

Check that HKC's three rules are loaded and enabled:

```sh
kubectl -n kube-system exec <tetragon-pod> -c tetragon -- tetra tracingpolicy list
```

You should see `hkc-sensitive-files`, `hkc-metadata-access` and
`hkc-privilege-change`, each enabled. The audit checks the same on every node
(`tetragon-rules-loaded`).

## From the file on the node

As root on the node:

```sh
tail -f /var/log/tetragon/tetragon.log
```

The file is readable by root only, because events contain command lines and
file names. It rotates at 50 MB, keeping five older files
(`tetragon.log.1` and so on), uncompressed. With `jq` on a machine you copied
the file to, the events of one namespace:

```sh
jq -c 'select(.. | .namespace? == "team-a")' tetragon.log
```

## What each kind of event looks like

Every event is a JSON object with one key that says its type, plus the node
name and time. The process, its pod (namespace, name, container, image) and
its parent are inside.

| Event | Type key | Comes from | What to look at |
|---|---|---|---|
| A process started in a pod | `process_exec` | Tetragon itself, no rule needed | `process.binary`, `process.arguments`, `process.pod`, `parent`; `process.process_credentials.uid` (0 means root) |
| A process ended | `process_exit` | Tetragon itself | Pairs with the exec |
| A service account token was read | `process_kprobe` with `policy_name` `hkc-sensitive-files` | `security_file_permission` | `args[0].file_arg.path` under `.../secrets/kubernetes.io/serviceaccount/` |
| `/etc/shadow` or `/etc/gshadow` was read | `process_kprobe`, `hkc-sensitive-files` | Same hook | `args[0].file_arg.path` |
| A connection to a cloud metadata address | `process_kprobe`, `hkc-metadata-access` | `tcp_connect` | `args[0].sock_arg.daddr`, for example `169.254.169.254` |
| A request for root's user or group ID | `process_kprobe`, `hkc-privilege-change` | `setuid`, `setgid` and relatives | `function_name`; the attempt is recorded even when refused |
| Capabilities added | `process_kprobe`, `hkc-privilege-change` | `security_capset` | `function_name` is `security_capset` |
| A user namespace created without `CAP_SYS_ADMIN` | `process_kprobe`, `hkc-privilege-change` | `create_user_ns` | |

HKC's rules carry the tag `hkc.log-6` and a message starting with `HKC:`,
for example `HKC: sensitive file read in a pod`. Filter on those at your
receiver.

These field names are the ones the VM test (`tests/vm/tetragon.sh`) reads, so
they match Tetragon 1.8.0.

## Turning events into alerts

Tetragon only records. Some starting points for alerts at your receiver:

- a `process_exec` of a shell (`/bin/sh`, `/bin/bash`, `ash`, `dash`, `zsh`)
  in a namespace that should never have one;
- any `hkc-sensitive-files` event for `/etc/shadow`;
- any `hkc-metadata-access` event: the network blocks it, so someone tried;
- `process_credentials.uid` 0 outside `kube-system` and the platform
  namespaces, which pod security should make impossible;
- `hkc-privilege-change` events from your application namespaces.

Expect noise from token reads: programs that use the Kubernetes API read their
token about once a minute (rate-limited to one event per minute per thread and
file).
