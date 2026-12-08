#!/bin/bash
# usage: k3s-agent-token.sh <agent node>
# Copies the current join token from a server to /etc/rancher/k3s/agent-token (600, root) on the
# agent over an SSH pipe, makes k3s-node.service read it with --token-file, and restarts the agent.
# The token is never printed. No drain is needed: restarting the agent does not restart its pods.
h=$1; U=/etc/systemd/system/k3s-node.service
ssh -o BatchMode=yes rasppi5-03 'sudo cat /var/lib/rancher/k3s/server/token' | ssh -o BatchMode=yes $h '
set -e; U='$U'
sudo install -d -m 755 -o root -g root /etc/rancher/k3s
sudo install -m 600 -o root -g root /dev/stdin /etc/rancher/k3s/agent-token
[ "$(sudo cut -c1-3 /etc/rancher/k3s/agent-token)" = K10 ] || { echo "token file bad"; exit 1; }
sudo test -f $U.pre-homelab191 || sudo install -m 600 -o root -g root $U $U.pre-homelab191
sudo sed -i -E "s#--token[= ]+[^ \\]+#--token-file /etc/rancher/k3s/agent-token#" $U
sudo chmod 644 $U
[ "$(grep -c -- "--token-file /etc/rancher/k3s/agent-token" $U)" = 1 ] && [ "$(grep -c -E -- "--token[= ]" $U)" = 0 ] && ! grep -q K10 $U || { echo "unit edit failed"; exit 1; }
sudo systemctl daemon-reload && sudo systemctl restart k3s-node; sleep 15
echo "$(hostname): unit $(stat -c %a $U), token file $(sudo stat -c "%a %U" /etc/rancher/k3s/agent-token) sha $(sudo sha256sum /etc/rancher/k3s/agent-token | cut -c1-8), k3s-node $(systemctl is-active k3s-node), auth errors: $(sudo journalctl -u k3s-node --since "-20s" --no-pager | grep -c -i -E "401|unauthorized|invalid token|not authorized")"
grep -A4 "ExecStart" $U | sed -E "s/K10[^ ]+/<masked>/"' || { echo "FAILED on $h"; exit 1; }
end=$((SECONDS+120)); until [ "$(kubectl get node $h --no-headers | awk '{print $2}')" = Ready ] || [ $SECONDS -gt $end ]; do sleep 5; done
kubectl get node $h --no-headers | awk '{print "   ",$1,$2}'; [ "$(kubectl get node $h --no-headers | awk '{print $2}')" = Ready ]
