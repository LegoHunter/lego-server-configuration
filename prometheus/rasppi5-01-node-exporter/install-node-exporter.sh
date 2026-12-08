#!/usr/bin/env bash
# Installs node_exporter on rasppi5-01 so the cluster's Prometheus can read the host's CPU, memory,
# disk, filesystem and network metrics, and whether mysql.service is running (HOMELAB-123).
#
# rasppi5-01 is not a Kubernetes node, so the node-exporter DaemonSet does not cover it. This is
# Ubuntu's own package (prometheus-node-exporter), run by systemd as the unprivileged user
# "prometheus", listening on port 9100. Prometheus scrapes it through the job
# rasppi5-01-node-exporter in ../prometheus-values.yaml.
#
# What it does:
#   1. Installs the package without its recommended extras. The extras (the
#      prometheus-node-exporter-collectors package) add timers for apt, SMART and NVMe text files,
#      which are not wanted here.
#   2. Writes /etc/default/prometheus-node-exporter: the default collectors, plus the systemd
#      collector limited to the units in UNITS.
#   3. Enables and restarts the service, and checks the metrics it serves.
#
# Run on rasppi5-01 as a user with sudo:
#   bash install-node-exporter.sh
# From a PC:
#   ssh rasppi5-01 'bash -s' < install-node-exporter.sh
#
# Optional:
#   UNITS       systemd units to report, as a regular expression (default: mysql\.service)
#   LISTEN      listen address (default: :9100, every interface; the host has no firewall, and the
#               cluster's pods reach it from the node addresses)
#   DRY_RUN=1   print what would be done and change nothing
#
# Safe to re-run: the package is left as it is when installed, the defaults file is rewritten, and
# the service is restarted.
#
# Remove:
#   sudo apt purge prometheus-node-exporter
# and take the scrape job and the rasppi5-01-host rules out of the Prometheus values.
set -euo pipefail

UNITS="${UNITS:-mysql\\.service}"
LISTEN="${LISTEN:-:9100}"
DRY_RUN="${DRY_RUN:-0}"
DEFAULTS=/etc/default/prometheus-node-exporter
ARGS="--web.listen-address=${LISTEN} --collector.systemd --collector.systemd.unit-include=^(${UNITS})\$"

run() {
  if [ "$DRY_RUN" = 1 ]; then echo "dry run: $*"; else "$@"; fi
}

echo "== package"
if dpkg-query -W -f='${Status}' prometheus-node-exporter 2>/dev/null | grep -q "install ok installed"; then
  echo "prometheus-node-exporter: already installed ($(dpkg-query -W -f='${Version}' prometheus-node-exporter))"
else
  run sudo apt-get update -q
  run sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends prometheus-node-exporter
fi

echo "== $DEFAULTS"
content="# Written by lego-server-configuration/prometheus/rasppi5-01-node-exporter/install-node-exporter.sh.
# Change it there and re-run the script.
ARGS=\"${ARGS}\""
echo "$content"
if [ "$DRY_RUN" != 1 ]; then
  printf '%s\n' "$content" | sudo tee "$DEFAULTS" >/dev/null
fi

echo "== service"
run sudo systemctl enable prometheus-node-exporter
run sudo systemctl restart prometheus-node-exporter
[ "$DRY_RUN" = 1 ] && { echo "dry run: nothing was changed"; exit 0; }

echo "== check"
port="${LISTEN##*:}"
metrics=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  metrics=$(curl -fsS --max-time 5 "http://127.0.0.1:${port}/metrics" 2>/dev/null) && break
  sleep 1
done
[ -n "$metrics" ] || { echo "node_exporter does not answer on port ${port}" >&2; exit 1; }

systemctl is-active prometheus-node-exporter
for wanted in node_cpu_seconds_total node_memory_MemAvailable_bytes \
              'node_filesystem_avail_bytes{.*mountpoint="/"' node_network_receive_bytes_total \
              'node_systemd_unit_state{name="mysql.service",state="active"'; do
  if grep -q "^${wanted}" <<<"$metrics"; then
    echo "ok       ${wanted}"
  else
    echo "MISSING  ${wanted}" >&2
    missing=1
  fi
done
[ -z "${missing:-}" ] || exit 1
echo "node_exporter is serving the host metrics on port ${port}"
