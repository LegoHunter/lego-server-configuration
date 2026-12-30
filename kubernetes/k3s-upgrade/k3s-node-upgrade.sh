#!/bin/bash
# usage: k3s-node-upgrade.sh <node> <version> <unit> [reboot]     unit: k3s (server) or k3s-node (agent)
# Cordon and drain, switch /usr/local/bin/k3s to the fetched binary, restart the unit, wait for
# Ready on the new version, uncordon. On any failure the node is left cordoned for inspection.
# With "reboot" the whole node is restarted in place of the unit, while it is still drained. Use it
# when the new containerd has to load a new default AppArmor profile: containerd loads it only when
# none of that name is loaded, and the old one stays loaded until the node restarts.
# Run k3s-fetch.sh on the node first. Needs the lcms-admin context and SSH with sudo.
set -uo pipefail
N="$1"; V="$2"; UNIT="$3"; HOW="${4:-restart}"; A="kubectl --context lcms-admin"
echo "$(date -u +%T) [$N] cordon+drain"
$A cordon "$N" >/dev/null || exit 1
$A drain "$N" --ignore-daemonsets --delete-emptydir-data --timeout=300s 2>&1 | grep -v -E "^(Warning: ignoring|evicting pod|pod/.* evicted)" | tail -5
[ "${PIPESTATUS[0]}" = 0 ] || { echo "DRAIN FAILED - node left cordoned"; exit 1; }
if [ "$HOW" = reboot ]; then
  echo "$(date -u +%T) [$N] swap binary, reboot the node"
  ssh -o BatchMode=yes "$N" "sudo install -m 755 -o root -g root '/usr/local/bin/k3s.$V' /usr/local/bin/k3s && sudo systemctl reboot" || echo "    (the SSH session ended with the reboot)"
  WAIT=900
else
  echo "$(date -u +%T) [$N] swap binary, restart $UNIT"
  ssh -o BatchMode=yes "$N" "sudo install -m 755 -o root -g root '/usr/local/bin/k3s.$V' /usr/local/bin/k3s && sudo systemctl restart $UNIT" || { echo "RESTART FAILED"; exit 1; }
  WAIT=420
fi
end=$((SECONDS+WAIT)); until [ "$(kubectl get node "$N" --no-headers 2>/dev/null | awk '{print $2"|"$5}')" = "Ready,SchedulingDisabled|$V" ] || [ $SECONDS -gt $end ]; do sleep 10; done
kubectl get node "$N" --no-headers | awk '{print "   ",$1,$2,$5}'
[ "$(kubectl get node "$N" --no-headers | awk '{print $2"|"$5}')" = "Ready,SchedulingDisabled|$V" ] || { echo "NOT READY ON $V - node left cordoned"; exit 1; }
$A uncordon "$N" >/dev/null && echo "$(date -u +%T) [$N] uncordoned"
