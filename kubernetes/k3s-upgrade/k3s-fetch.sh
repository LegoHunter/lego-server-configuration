#!/bin/bash
# Runs ON a node:  ssh <node> 'bash -s <version>' < k3s-fetch.sh
# Downloads the arm64 k3s binary, checks it against the release's sha256, and stores it as
# /usr/local/bin/k3s.<version>. Also keeps a copy of the running binary under its own version.
# Does not change the live binary.
set -euo pipefail
V="$1"; U="https://github.com/k3s-io/k3s/releases/download/${V//+/%2B}"; D=/usr/local/bin/k3s.$V
cd /tmp; curl -fsSL -o k3s-arm64 "$U/k3s-arm64"; curl -fsSL -o sha.txt "$U/sha256sum-arm64.txt"
grep ' k3s-arm64$' sha.txt | sha256sum -c - >/dev/null
sudo install -m 755 -o root -g root k3s-arm64 "$D"; rm -f k3s-arm64 sha.txt
CUR=$(/usr/local/bin/k3s --version | head -1 | awk '{print $3}')
[ -f "/usr/local/bin/k3s.$CUR" ] || sudo cp -p /usr/local/bin/k3s "/usr/local/bin/k3s.$CUR"
echo "$(hostname): fetched $("$D" --version | head -1 | awk '{print $3}') sha-ok; old kept: $(ls /usr/local/bin | grep '^k3s\.v' | tr '\n' ' ')"
