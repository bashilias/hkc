#!/bin/bash
# LOG-3, LOG-4: the log sender delivers audit, journal, Tetragon and
# container logs to a receiver over TLS, keeps what it could not send during
# an outage and delivers it afterwards. Runs in the tools container after
# tests/vm/run.sh has built the cluster. Test harness only.
set -euo pipefail
cd "$(dirname "$0")/../.."

cache=$PWD/.cache/vm
port=${HKC_SSH_PORT:-2222}
log_port=$((port + 7))
dir=$cache/log-receiver
export ANSIBLE_COLLECTIONS_PATH=$cache/collections ANSIBLE_DEPRECATION_WARNINGS=false
ssh_opts=(-i "$cache/id_ed25519" -o IdentitiesOnly=yes -p "$port" -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
on_node() { ssh "${ssh_opts[@]}" hkc-admin@127.0.0.1 'sudo bash -s'; }
fail() { echo "FAIL $*"; exit 1; }

rm -rf "$dir"; mkdir -p "$dir"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=hkc-test-logs \
  -addext subjectAltName=IP:10.0.2.2 -addext basicConstraints=critical,CA:TRUE \
  -keyout "$dir/tls.key" -out "$dir/tls.crt" 2>/dev/null
token=$(openssl rand -hex 16)

receiver_pid=""
start_receiver() {
  python3 -I tests/vm/log_receiver.py "$1" "$dir" "$log_port" 2>>"$dir/receiver.log" &
  receiver_pid=$!
  for _ in $(seq 30); do
    python3 -I -c 'import socket, sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$log_port" \
      2>/dev/null && return 0
    sleep 1
  done
  fail "log-receiver-started"
}
stop_receiver() {
  [ -n "$receiver_pid" ] || return 0
  kill "$receiver_pid" 2>/dev/null || true
  wait "$receiver_pid" 2>/dev/null || true
  receiver_pid=""
}
trap stop_receiver EXIT

# The role's variables for one destination type.
write_vars() {
  python3 -I - "$dir" "$log_port" "$1" "$token" <<'PY'
import json, pathlib, sys
d, port, kind, token = pathlib.Path(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]
dest = {"type": kind, "host": "10.0.2.2", "port": port, "cidrs": ["10.0.2.2/32"],
        "ca": (d / "tls.crt").read_text()}
if kind == "otlp":
    dest["headers"] = {"Authorization": f"Bearer {token}"}
(d / f"{kind}.json").write_text(json.dumps({"hkc_log_destination": dest}))
PY
}

# Cause one event of each kind, all carrying the marker $1.
probe() {
  on_node <<EOF
set -e
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "\$@"; }
k -n default create configmap hkc-log-audit-$1 >/dev/null
k -n default delete configmap hkc-log-audit-$1 >/dev/null
logger -t hkc-log-probe hkc-log-journal-$1
mkdir -p /var/log/tetragon
echo '{"hkc_probe":"hkc-log-tetragon-$1"}' >> /var/log/tetragon/hkc-probe.log
EOF
}

# Wait until a message with the text $1 (and, if given, $2) arrived.
arrived() {
  for _ in $(seq "${3:-60}"); do
    grep -qaF -- "${2:-$1}" <<<"$(grep -aF -- "$1" "$dir/received" 2>/dev/null)" && return 0
    sleep 5
  done
  return 1
}
check_arrived() {
  local m=$1 what=$2
  arrived "hkc-log-audit-$m" kube-apiserver-audit || fail "$what-audit-event-arrived"
  echo "PASS $what-audit-event-arrived"
  arrived "hkc-log-journal-$m" hkc-log-probe || fail "$what-journal-entry-arrived"
  echo "PASS $what-journal-entry-arrived"
  arrived "hkc-log-tetragon-$m" tetragon || fail "$what-tetragon-event-arrived"
  echo "PASS $what-tetragon-event-arrived"
}

# --- syslog over TLS -------------------------------------------------------
write_vars syslog
write_vars otlp
start_receiver syslog
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml -e "@$dir/syslog.json" > "$cache/run-logging1.log" \
  || fail "log-sender-installed; see $cache/run-logging1.log"
echo "PASS log-sender-installed"
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml -e "@$dir/syslog.json" > "$cache/run-logging2.log" \
  || fail "log-sender-second-run; see $cache/run-logging2.log"
grep -qE 'node1 +: ok=[0-9]+ +changed=0 ' "$cache/run-logging2.log" \
  || fail "log-sender-second-run-changes-nothing; see $cache/run-logging2.log"
echo "PASS log-sender-second-run-changes-nothing"

m=$(openssl rand -hex 4)
probe "$m"
check_arrived "$m" syslog
arrived '[kubernetes ' 'pod_name="' || fail "syslog-container-log-arrived"
echo "PASS syslog-container-log-arrived"

ansible-playbook -i "$cache/inventory.ini" playbooks/audit.yml -e "@$dir/syslog.json" \
  -e "hkc_audit_report_dir=$cache/audit-logging" > "$cache/audit-logging.log" 2>&1 \
  || fail "audit-with-log-sender; see $cache/audit-logging.log"
python3 -I -c 'import json, sys; r = json.load(open(sys.argv[1])); sys.exit(not any(c["name"] == "log-sender-running" and c["result"] == "pass" for c in r["checks"]))' \
  "$cache/audit-logging/node1.json" || fail "audit-with-log-sender: log-sender-running did not pass"
echo "PASS audit-with-log-sender"

# --- an outage: nothing is lost ---------------------------------------------
stop_receiver
# Syslog has no acknowledgement: what was written into a connection the
# moment the receiver died is gone. Give the sender time to notice on other
# logs, so the probe meets a refused connection and is buffered.
sleep 20
m=$(openssl rand -hex 4)
probe "$m"
sleep 20
chunks=$(on_node <<'EOF'
find /var/lib/hkc/fluent-bit/buffer -type f -name '*.flb' | wc -l
EOF
)
[ "$chunks" -gt 0 ] || fail "log-buffer-on-disk-during-outage: no chunks"
echo "PASS log-buffer-on-disk-during-outage ($chunks chunks)"
start_receiver syslog
check_arrived "$m" after-outage

# --- OpenTelemetry over HTTPS -----------------------------------------------
stop_receiver
start_receiver otlp
ansible-playbook -i "$cache/inventory.ini" playbooks/site.yml -e "@$dir/otlp.json" > "$cache/run-logging-otlp.log" \
  || fail "log-sender-otlp-installed; see $cache/run-logging-otlp.log"
# RKE2 upgrades the chart after the run; wait until the new pods run.
on_node <<'EOF' || fail "log-sender-switched-to-otlp"
k() { /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml "$@"; }
for _ in $(seq 60); do
  k -n hkc-logging get configmap fluent-bit -o jsonpath='{.data.fluent-bit\.conf}' | grep -q 'Name opentelemetry' && break
  sleep 5
done
sleep 10
k -n hkc-logging rollout status daemonset/fluent-bit --timeout=300s
EOF
echo "PASS log-sender-switched-to-otlp"
m=$(openssl rand -hex 4)
probe "$m"
arrived "hkc-log-audit-$m" "" 72 || fail "otlp-audit-event-arrived"
echo "PASS otlp-audit-event-arrived"
grep -qaF "POST /v1/logs Bearer $token" "$dir/received" || fail "otlp-sends-authorization-header"
echo "PASS otlp-sends-authorization-header"
stop_receiver
