#!/bin/bash
# The VM test: boot Leap Micro, run the playbook twice, run the checks.
# Runs inside the tools container: tools/in-container.sh tests/vm/run.sh
# Test harness only; see documentation/development.md.
set -euo pipefail
cd "$(dirname "$0")/../.."

cache=$PWD/.cache/vm
port=${HKC_SSH_PORT:-2222}
api_port=$((port + 1)) kubelet_port=$((port + 2)) http_port=$((port + 3)) https_port=$((port + 4))
mkdir -p "$cache"

log() { echo "[vm-test] $*"; }

# --- 1. the image: download once, verify every run --------------------------
name=$(tests/vm/image.sh)

# --- 2. fresh disks, an SSH key and the first-boot scripts -----------------
# HKC_SERVERS and HKC_AGENTS (default 1 and 0) choose the layout. With
# more than one node, every VM gets a second network card on a private
# network (192.168.76.0/24, a QEMU multicast socket unique to this run) for
# cluster traffic; the first card is QEMU's user network for SSH and the
# internet, as before.
servers=${HKC_SERVERS:-1} agents=${HKC_AGENTS:-0}
nodes=$((servers + agents))
if [ "$nodes" = 1 ]; then mem=6144 cpus=4; else mem=4608 cpus=2; fi
# HKC_VM_MEMORY (MiB) for a laptop with less free memory: one number for
# every VM, or one per node in order, comma-separated (servers, then agents).
# The first server carries every component alone until the others join.
IFS=, read -r -a mems <<<"${HKC_VM_MEMORY:-$mem}"
node_mem() { echo "${mems[$(($1 - 1))]:-${mems[-1]}}"; }
node_ip() { echo "192.168.76.$((10 + $1))"; }
node_port() { if [ "$1" = 1 ]; then echo "$port"; else echo $((port + 30 + $1)); fi; }
[ -f "$cache/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C hkc-vm-test -f "$cache/id_ed25519"
for i in $(seq "$nodes"); do
  rm -f "$cache/node$i.qcow2" "$cache/serial-node$i.log"
  qemu-img create -q -f qcow2 -F qcow2 -b "$name" "$cache/node$i.qcow2" 40G
  {
    cat <<SCRIPT
#!/bin/bash
# Combustion runs this once, as root, on the first boot of the test VM.
set -euo pipefail
echo hkc-node$i > /etc/hostname
# A named admin user with a key and sudo; the role refuses to run as root.
findmnt /home >/dev/null || mount /home
useradd --create-home --user-group --comment 'HKC test admin' hkc-admin
install -d -m 0700 -o hkc-admin -g hkc-admin /home/hkc-admin/.ssh
echo '$(cat "$cache/id_ed25519.pub")' > /home/hkc-admin/.ssh/authorized_keys
chown hkc-admin:hkc-admin /home/hkc-admin/.ssh/authorized_keys
chmod 0600 /home/hkc-admin/.ssh/authorized_keys
echo 'hkc-admin ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/hkc-admin
chmod 0440 /etc/sudoers.d/hkc-admin
systemctl enable sshd.service
SCRIPT
    [ "$nodes" = 1 ] || cat <<SCRIPT
# The cluster network, on the card with this MAC address; no default route.
cat > /etc/NetworkManager/system-connections/hkc-cluster.nmconnection <<NM
[connection]
id=hkc-cluster
type=ethernet
[ethernet]
mac-address=52:54:00:76:00:$(printf %02x "$i")
[ipv4]
method=manual
address1=$(node_ip "$i")/24
never-default=true
[ipv6]
method=disabled
NM
chmod 0600 /etc/NetworkManager/system-connections/hkc-cluster.nmconnection
SCRIPT
  } > "$cache/combustion-node$i.sh"
  cp /usr/share/qemu/ovmf-x86_64-4m-vars.bin "$cache/vars-node$i.bin"

  # --- 3. boot ------------------------------------------------------------
  fwd="hostfwd=tcp:127.0.0.1:$(node_port "$i")-:22"
  [ "$i" = 1 ] && fwd="$fwd,hostfwd=tcp:127.0.0.1:$api_port-:6443,hostfwd=tcp:127.0.0.1:$kubelet_port-:10250,hostfwd=tcp:127.0.0.1:$http_port-:80,hostfwd=tcp:127.0.0.1:$https_port-:443"
  cluster_net=()
  [ "$nodes" = 1 ] || cluster_net=(-netdev "socket,id=n1,mcast=230.76.0.1:$((port + 40))"
    -device "virtio-net-pci,netdev=n1,mac=52:54:00:76:00:$(printf %02x "$i")")
  qemu-system-x86_64 -name "hkc-node$i" -machine q35,accel=kvm -cpu host -smp "$cpus" -m "$(node_mem "$i")" \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=/usr/share/qemu/ovmf-x86_64-4m-code.bin \
    -drive "if=pflash,format=raw,unit=1,file=$cache/vars-node$i.bin" \
    -drive "file=$cache/node$i.qcow2,if=virtio,format=qcow2" \
    -fw_cfg "name=opt/org.opensuse.combustion/script,file=$cache/combustion-node$i.sh" \
    -netdev "user,id=n0,$fwd" -device virtio-net-pci,netdev=n0 "${cluster_net[@]}" \
    -device virtio-rng-pci -display none -serial "file:$cache/serial-node$i.log" \
    -daemonize -pidfile "$cache/qemu-node$i.pid"
done
ln -sf serial-node1.log "$cache/serial.log"
stop_vm() {
  local f
  for f in "$cache"/qemu-node*.pid; do
    [ -f "$f" ] && kill "$(cat "$f")" 2>/dev/null; rm -f "$f"
  done
}
# With HKC_KEEP_VM=1 the VMs stay up after the test, also after a failure, for
# inspection. QEMU runs inside the tools container, so the script waits here
# and keeps the container alive until someone stops it.
keep_vm() {
  log "VMs kept: ssh -i .cache/vm/id_ed25519 -p $port hkc-admin@127.0.0.1 (node1); stop the container to end them"
  sleep infinity
}
if [ "${HKC_KEEP_VM:-0}" = 1 ]; then trap keep_vm EXIT; else trap stop_vm EXIT; fi

# The VMs are new on every run, so their host keys are too: nothing to pin.
ssh_opts=(-i "$cache/id_ed25519" -p "$port" -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5)
on() { local i=$1; shift; ssh "${ssh_opts[@]}" -p "$(node_port "$i")" hkc-admin@127.0.0.1 "$@"; }
log "waiting for SSH on $nodes node(s)"
for i in $(seq "$nodes"); do
  for _ in $(seq 120); do
    ssh "${ssh_opts[@]}" -p "$(node_port "$i")" hkc-admin@127.0.0.1 true 2>/dev/null && break
    sleep 5
  done
  ssh "${ssh_opts[@]}" -p "$(node_port "$i")" hkc-admin@127.0.0.1 true \
    || { log "no SSH on node$i; see $cache/serial-node$i.log"; exit 1; }
done

# --- 4. the playbook, twice -------------------------------------------------
host_line() { # host_line N: one inventory line
  local extra=""
  [ "$nodes" = 1 ] || extra=" hkc_rke2_node_ip=$(node_ip "$1")"
  echo "node$1 ansible_host=127.0.0.1 ansible_port=$(node_port "$1")$extra"
}
{
  echo "[hkc_servers]"
  for i in $(seq "$servers"); do host_line "$i"; done
  echo; echo "[hkc_agents]"
  for i in $(seq $((servers + 1)) "$nodes"); do host_line "$i"; done
  cat <<INV

[all:vars]
ansible_user=hkc-admin
ansible_ssh_private_key_file=$cache/id_ed25519
ansible_ssh_common_args='-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null'
# QEMU's user network: connections from the host arrive from 10.0.2.2.
hkc_admin_cidrs=["10.0.2.2/32"]
hkc_node_cidrs=$([ "$nodes" = 1 ] && echo '[]' || echo '["192.168.76.0/24"]')
hkc_longhorn_replicas=$([ "$nodes" -ge 3 ] && echo 3 || echo 1)
hkc_single_server_ok=$([ "$servers" -ge 3 ] && echo false || echo true)
hkc_longhorn_crypto_key=$(openssl rand -base64 48)
# kured looks for nodes to reboot every minute instead of every hour.
hkc_kured_period=1m
# SC-1: the tests run agnhost from Kubernetes' test image registry, which
# redirects to Google's and Amazon's storage.
hkc_image_registries_extra=["registry.k8s.io/e2e-test-images/"]
hkc_registry_fqdns_extra=["registry.k8s.io","*.registry.k8s.io","*-docker.pkg.dev","prod-registry-k8s-io-*.s3.dualstack.*.amazonaws.com"]
# SC-5: scan only the test namespaces, one image at a time; each scan downloads
# its image into the VM, whose disk lives on the small CI runner disk.
hkc_trivy_exclude_namespaces=["kube-system","longhorn-system","cosign-system","trivy-system","hkc-logging"]
hkc_trivy_concurrent_scans=1
# SC-2: images under these globs must be signed by policy-controller's
# release workflow; tests/vm/supply-chain.sh tries one that is and one that is not.
hkc_image_signature_policies=[{"name":"hkc-test","spec":{"images":[{"glob":"ghcr.io/sigstore/policy-controller/**"},{"glob":"registry.k8s.io/e2e-test-images/**"}],"authorities":[{"keyless":{"url":"https://fulcio.sigstore.dev","identities":[{"issuer":"https://token.actions.githubusercontent.com","subjectRegExp":"^https://github[.]com/sigstore/policy-controller/[.]github/workflows/release[.]yaml@refs/tags/v.*\$"}]}}]}}]
INV
} > "$cache/inventory.ini"
mkdir -p "$cache/collections/ansible_collections/bashilias"
ln -sfn "$PWD" "$cache/collections/ansible_collections/bashilias/hkc"
export ANSIBLE_COLLECTIONS_PATH=$cache/collections ANSIBLE_DEPRECATION_WARNINGS=false
# A node busy starting RKE2 on a small runner can take more than Ansible's
# default to answer sudo; that counts as unreachable and is not retried.
export ANSIBLE_TIMEOUT=30
log "first run ($servers server(s), $agents agent(s))"
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml | tee "$cache/run1.log"
log "second run: must change nothing"
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml | tee "$cache/run2.log"
if grep -vqE ' changed=0 ' <<<"$(grep -E '^node[0-9]+ +: ' "$cache/run2.log")"; then
  log "second run changed something"; exit 1
fi

# --- 5. the audit, as an operator runs it ---------------------------
log "audit"
audit_ok=0
ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "hkc_audit_report_dir=$cache/audit" \
  > "$cache/audit.log" 2>&1 || audit_ok=$?
python3 -I - "$cache"/audit/node*.json <<'PY'
import json, sys
for path in sys.argv[1:]:
  r = json.load(open(path))
  print(f'--- {r["node"]}')
  v = r["versions"]
  print(f'ran against RKE2 {v["rke2"]}, Kubernetes {v["kubernetes"]}, {v["os"]}, kernel {v["kernel"]}')
  for c in r["checks"]:
    print(f'{c["result"].upper():4} {c["name"]} [{",".join(c["controls"])}]')
    if c["result"] == "fail":
        print("    " + c["evidence"].replace("\n", "\n    "))
  kb = r["kube_bench"]
  print(f'kube-bench {kb["benchmark"]}: {kb["pass"]} pass, {kb["fail"]} fail, {kb["warn"]} warn; '
        f'failed: {", ".join(kb["failed"]) or "none"} (enforced: {kb["enforced"]})')
  # EVD-3: one line per framework.
  for s in r["frameworks"].values():
    print(f'{s["name"]}: {s["requirements"]} requirements, {s["pass"]} pass, '
          f'{s["fail"]} fail, {s["operator"]} operator')
PY
[ "$audit_ok" = 0 ] || { log "audit failed; see $cache/audit.log"; exit 1; }
# NODE-10, from outside: root may not log in, not even with the right key.
if ssh "${ssh_opts[@]}" -o BatchMode=yes root@127.0.0.1 true 2>/dev/null; then
  echo "FAIL ssh-refuses-root"; exit 1
fi
echo "PASS ssh-refuses-root"
# NODE-9, from outside: the API answers the administration network (401 without
# credentials); the kubelet port is dropped by the host firewall.
code=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$api_port/version" || true)
[ "$code" = 401 ] || { echo "FAIL firewall-allows-api: got '$code'"; exit 1; }
echo "PASS firewall-allows-api"
if curl -sk --max-time 10 -o /dev/null "https://127.0.0.1:$kubelet_port/healthz"; then
  echo "FAIL firewall-drops-kubelet"; exit 1
fi
echo "PASS firewall-drops-kubelet"
# NET-6, from outside: Traefik answers HTTPS (404: no route yet) and redirects
# plain HTTP to HTTPS.
code=$(curl -sk --max-time 10 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$https_port/" || true)
[ "$code" = 404 ] || { echo "FAIL ingress-serves-https: got '$code'"; exit 1; }
echo "PASS ingress-serves-https"
# NET-6: TLS 1.2 is the minimum; a TLS 1.1 client gets no connection.
if curl -sk --max-time 10 --tls-max 1.1 -o /dev/null "https://127.0.0.1:$https_port/"; then
  echo "FAIL ingress-refuses-tls11"; exit 1
fi
echo "PASS ingress-refuses-tls11"
code=$(curl -s --max-time 10 -o /dev/null -w '%{http_code} %{redirect_url}' "http://127.0.0.1:$http_port/" || true)
[[ $code == 30[18]\ https://* ]] || { echo "FAIL ingress-redirects-http: got '$code'"; exit 1; }
echo "PASS ingress-redirects-http"

log "secrets encryption and key rotation"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/secrets.sh

log "network rules"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/network.sh

log "workload and token rules"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/workloads.sh

log "sample application"
out=$(on 1 'sudo bash -s' < tests/vm/sample-app.sh)
grep -v '^VOLUME ' <<<"$out" || true
if read -r _ vnode pv <<<"$(grep '^VOLUME ' <<<"$out")" && [ -n "${pv:-}" ]; then
  if grep -q 'type: *LUKS2' <<<"$(on "${vnode#hkc-node}" "sudo cryptsetup status $pv" 2>&1)"; then
    echo "PASS volume-encrypted-on-node ($vnode)"
  else echo "FAIL volume-encrypted-on-node ($vnode)"; exit 1; fi
fi
body=""
for _ in $(seq 12); do
  body=$(curl -sk --max-time 10 --resolve "app.hkc.test:$https_port:127.0.0.1" \
    "https://app.hkc.test:$https_port/hostname" || true)
  [[ $body == app-* ]] && break
  sleep 5
done
[[ $body == app-* ]] || { echo "FAIL sample-app-reachable-over-https: got '$body'"; exit 1; }
echo "PASS sample-app-reachable-over-https ($body)"

log "restore from an etcd snapshot"
on 1 'sudo bash -s -- save' < tests/vm/restore.sh
for i in $(seq 2 "$servers"); do on "$i" 'sudo systemctl stop rke2-server'; done
on 1 'sudo bash -s -- reset' < tests/vm/restore.sh
# The other servers drop their etcd data and join the restored cluster.
for i in $(seq 2 "$servers"); do
  on "$i" 'sudo rm -rf /var/lib/rancher/rke2/server/db && sudo systemctl start rke2-server'
done
on 1 'sudo bash -s -- finish' < tests/vm/restore.sh
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml -n hkc-sample rollout status deployment/app --timeout=300s' >/dev/null
got=$(ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml -n hkc-sample exec deploy/app -- cat /data/probe' || true)
[ "$got" = hkc ] || { echo "FAIL volume-data-after-restore: '$got'"; exit 1; }
echo "PASS volume-data-after-restore"
ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "hkc_audit_report_dir=$cache/audit-after-restore" \
  > "$cache/audit-after-restore.log" 2>&1 || { echo "FAIL audit-after-restore; see $cache/audit-after-restore.log"; exit 1; }
echo "PASS audit-after-restore"

log "reboots through kured"
on 1 'sudo bash -s' < tests/vm/reboot-app.sh
# What transactional-update does after an update: mark the node. With
# several nodes, mark two at once (the last node and the second server, or
# the last two); kured must reboot them one after the other.
targets=("$nodes"); [ "$nodes" -gt 2 ] && targets=("$nodes" "$([ "$servers" -ge 2 ] && echo 2 || echo $((nodes - 1)))")
declare -A boot0
for t in "${targets[@]}"; do boot0[$t]=$(on "$t" cat /proc/sys/kernel/random/boot_id); done
rm -f "$cache/probe.stop" "$cache/probe.result"
( fails=0 total=0 most_down=0
  while [ ! -f "$cache/probe.stop" ]; do
    code=$(curl -sk --max-time 3 -o /dev/null -w '%{http_code}' --resolve "reboot.hkc.test:$https_port:127.0.0.1" \
      "https://reboot.hkc.test:$https_port/hostname" || true)
    total=$((total + 1)); [ "$code" = 200 ] || fails=$((fails + 1))
    down=$(on 1 "sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes \
      -o jsonpath='{range .items[*]}{.spec.unschedulable}{\"\\n\"}{end}'" 2>/dev/null | grep -c true || true)
    [ "${down:-0}" -gt "$most_down" ] && most_down=$down
    sleep 2
  done
  echo "$fails $total $most_down" > "$cache/probe.result" ) &
for t in "${targets[@]}"; do on "$t" 'sudo touch /var/run/reboot-required'; done
for t in "${targets[@]}"; do
  rebooted=""
  for _ in $(seq 120); do
    b=$(on "$t" cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)
    [ -n "$b" ] && [ "$b" != "${boot0[$t]}" ] && { rebooted=1; break; }
    sleep 10
  done
  [ -n "$rebooted" ] || { echo "FAIL kured-rebooted-node$t"; exit 1; }
  echo "PASS kured-rebooted-node$t"
done
# Back in service: Ready and no longer cordoned.
for _ in $(seq 60); do
  state=$(on 1 "sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml get nodes \
    -o jsonpath='{range .items[*]}{.spec.unschedulable}{.status.conditions[?(@.type==\"Ready\")].status} {end}'" 2>/dev/null || true)
  [ -n "$state" ] && ! grep -qv '^True$' <<<"$(tr ' ' '\n' <<<"$state" | sed '/^$/d')" && break
  sleep 10
done
grep -qv '^True$' <<<"$(tr ' ' '\n' <<<"$state" | sed '/^$/d')" && { echo "FAIL nodes-back-in-service: $state"; exit 1; }
echo "PASS nodes-back-in-service"
touch "$cache/probe.stop"; wait
read -r fails total most_down < "$cache/probe.result"
if [ "$nodes" -gt 1 ]; then
  [ "$most_down" -le 1 ] || { echo "FAIL one-reboot-at-a-time: $most_down nodes cordoned at once"; exit 1; }
  echo "PASS one-reboot-at-a-time"
  [ "$fails" = 0 ] || { echo "FAIL no-downtime-during-reboots: $fails of $total requests failed"; exit 1; }
  echo "PASS no-downtime-during-reboots ($total requests)"
else
  echo "INFO single node: $fails of $total requests failed while it rebooted"
fi

log "volume backup to S3 and restore"
s3_port=$((port + 6)); s3_secret=$(openssl rand -hex 16)
rm -rf "$cache/s3"
tests/vm/s3.sh "$cache/s3" "$s3_port" hkc-test "$s3_secret" 2>"$cache/s3.log" &
s3_pid=$!
for _ in $(seq 30); do curl -sk --max-time 2 -o /dev/null "https://127.0.0.1:$s3_port/" && break; sleep 1; done
python3 -I - "$cache/s3" "$s3_port" "$s3_secret" <<'PY'
import json, pathlib, sys
d, port, secret = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
(d / "vars.json").write_text(json.dumps({"hkc_longhorn_backup": {
    "target": "s3://hkc-backups@us-east-1/", "endpoint": f"https://10.0.2.2:{port}",
    "access_key": "hkc-test", "secret_key": secret, "cidrs": ["10.0.2.2/32"], "port": int(port),
    "endpoint_ca": (d / "tls.crt").read_text()}}))
PY
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml -e "@$cache/s3/vars.json" > "$cache/run-backup.log"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/backup.sh
ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "@$cache/s3/vars.json" \
  -e "hkc_audit_report_dir=$cache/audit-backup" > "$cache/audit-backup.log" 2>&1 \
  || { echo "FAIL audit-with-backups; see $cache/audit-backup.log"; exit 1; }
echo "PASS audit-with-backups"
kill "$s3_pid"

log "audit log and log sender"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/audit-log.sh
tests/vm/logging.sh
log "runtime detection: Tetragon and its rules"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/tetragon.sh

log "supply chain"
ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s' < tests/vm/supply-chain.sh
ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "hkc_audit_report_dir=$cache/audit-supply-chain" \
  > "$cache/audit-supply-chain.log" 2>&1 || { echo "FAIL audit-with-scan-results; see $cache/audit-supply-chain.log"; exit 1; }
if python3 -I -c 'import json, sys; v = json.load(open(sys.argv[1]))["vulnerabilities"]; print("    " + json.dumps(v["namespaces"]["hkc-sample"])); sys.exit(v["enforced"])' \
  "$cache/audit-supply-chain/node1.json"; then echo "PASS audit-reports-vulnerabilities"
else echo "FAIL audit-reports-vulnerabilities; see $cache/audit-supply-chain/node1.json"; exit 1; fi

log "OIDC sign-in"
oidc_port=$((port + 5)); oidc_url=https://10.0.2.2:$oidc_port
python3 -I tests/vm/oidc_issuer.py setup "$cache/oidc" "$oidc_url"
python3 -I tests/vm/oidc_issuer.py serve "$cache/oidc" "$oidc_port" 2>"$cache/oidc.log" &
oidc_pid=$!
python3 -I - "$cache/oidc" "$oidc_url" <<'PY'
import json, pathlib, sys
d = pathlib.Path(sys.argv[1])
(d / "vars.json").write_text(json.dumps({"hkc_oidc_issuer_url": sys.argv[2], "hkc_oidc_client_id": "hkc-test",
                                         "hkc_oidc_certificate_authority": (d / "tls.crt").read_text()}))
PY
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml -e "@$cache/oidc/vars.json" > "$cache/run-oidc.log"
whoami() {
  curl -sk --max-time 10 -X POST -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
    -d '{"apiVersion":"authentication.k8s.io/v1","kind":"SelfSubjectReview"}' \
    -w '\n%{http_code}' "https://127.0.0.1:$api_port/apis/authentication.k8s.io/v1/selfsubjectreviews" || true
}
out=""
for _ in $(seq 24); do
  out=$(whoami "$(python3 -I tests/vm/oidc_issuer.py token "$cache/oidc" "$oidc_url" hkc-test)")
  [ "${out##*$'\n'}" = 201 ] && break; sleep 5
done
if python3 -I -c 'import json, sys; u = json.loads(sys.argv[1].rsplit("\n", 1)[0])["status"]["userInfo"]; sys.exit(not (u["username"] == "oidc:test@hkc.test" and "oidc:hkc-testers" in u["groups"]))' "$out" 2>/dev/null; then
  echo "PASS oidc-token-accepted-with-prefix"
else echo "FAIL oidc-token-accepted-with-prefix: $out"; exit 1; fi
out=$(whoami "$(python3 -I tests/vm/oidc_issuer.py token "$cache/oidc" "$oidc_url" hkc-test wrong-key)")
[ "${out##*$'\n'}" = 401 ] || { echo "FAIL oidc-forged-token-refused: $out"; exit 1; }
echo "PASS oidc-forged-token-refused"
out=$(whoami "$(python3 -I tests/vm/oidc_issuer.py token "$cache/oidc" "$oidc_url" another-client)")
[ "${out##*$'\n'}" = 401 ] || { echo "FAIL oidc-other-audience-refused: $out"; exit 1; }
echo "PASS oidc-other-audience-refused"
kill "$oidc_pid"

# --- 6. the role and the checks must refuse a broken node --------------------
log "negative tests"
tests/vm/negative.sh

log "passed"
