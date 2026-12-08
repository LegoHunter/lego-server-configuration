#!/bin/bash
# usage: k3s-node-upgrade.sh <node> <version> <unit>     unit: k3s (server) or k3s-node (agent)
# Cordon and drain, switch /usr/local/bin/k3s to the fetched binary, restart the unit, wait for
# Ready on the new version, uncordon. On any failure the node is left cordoned for inspection.
# Run k3s-fetch.sh on the node first. Needs the lcms-admin context and SSH with sudo.
set -uo pipefail
N="$1"; V="$2"; UNIT="$3"; A="kubectl --context lcms-admin"
echo "$(date -u +%T) [$N] cordon+drain"
$A cordon "$N" >/dev/null || exit 1
$A drain "$N" --ignore-daemonsets --delete-emptydir-data --timeout=300s 2>&1 | grep -v -E "^(Warning: ignoring|evicting pod|pod/.* evicted)" | tail -5
[ "${PIPESTATUS[0]}" = 0 ] || { echo "DRAIN FAILED - node left cordoned"; exit 1; }
echo "$(date -u +%T) [$N] swap binary, restart $UNIT"
ssh -o BatchMode=yes "$N" "sudo install -m 755 -o root -g root '/usr/local/bin/k3s.$V' /usr/local/bin/k3s && sudo systemctl restart $UNIT" || { echo "RESTART FAILED"; exit 1; }
end=$((SECONDS+420)); until [ "$(kubectl get node "$N" --no-headers 2>/dev/null | awk '{print $2"|"$5}')" = "Ready,SchedulingDisabled|$V" ] || [ $SECONDS -gt $end ]; do sleep 10; done
kubectl get node "$N" --no-headers | awk '{print "   ",$1,$2,$5}'
[ "$(kubectl get node "$N" --no-headers | awk '{print $2"|"$5}')" = "Ready,SchedulingDisabled|$V" ] || { echo "NOT READY ON $V - node left cordoned"; exit 1; }
$A uncordon "$N" >/dev/null && echo "$(date -u +%T) [$N] uncordoned"
