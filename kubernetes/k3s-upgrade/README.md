# k3s: version, upgrade and join token

How the k3s cluster is upgraded and how its join token is handled. Written from the upgrades of
2026-12-07 (HOMELAB-191), 2026-12-08 (HOMELAB-192) and 2026-12-30 (HOMELAB-241). Every command that changes the cluster needs the owner's go-ahead.

## Current state

| Item | Value |
|---|---|
| Version | v1.36.8+k3s1 on all nine nodes (containerd 2.3.8, embedded etcd 3.6.17) |
| Servers | `rasppi5-02`, `-03`, `-04`: unit `k3s.service`, started as plain `k3s server` |
| Server config | `/etc/rancher/k3s/config.yaml` (`disable: servicelb, traefik`), `config.yaml.d/50-resolv-conf.yaml`, `config.yaml.d/60-token-file.yaml` |
| Agents | `rasppi5-05` to `-10`: unit `k3s-node.service` (from k3s-ansible, not the install script's `k3s-agent`) |
| API address | 10.0.2.222, served by kube-vip on the servers |
| Server taint | `node-role.kubernetes.io/control-plane=true:NoSchedule` |
| Join token | root-only files, see "Join token" below |
| Ingress | the owner's Helm release `traefik` in namespace `traefik`. The Traefik bundled with k3s is disabled. |

## Rules for an upgrade

- One minor version at a time (1.35 → 1.36 → 1.37). Minors cannot be skipped. Being on the newest
  patch of the current minor first is recommended by Kubernetes, not required.
- Servers first, one at a time, then agents, one at a time.
- A server cannot go back once a hop changes the etcd minor version (3.5 → 3.6 came with 1.33.11).
  An agent can go back by switching to the kept binary.
- Read the warning at the top of every k3s release between the current and the target version
  (`gh api repos/k3s-io/k3s/releases/tags/<tag> --jq .body`) and the "Urgent Upgrade Notes" of the
  Kubernetes changelog for the target minor.
- Check what Redpanda supports before choosing a target: each Redpanda feature release lists a
  range of Kubernetes versions (see `../../redpanda/operator/README.md`).
- Check what TopoLVM supports as well: each release lists three Kubernetes versions. Upgrade its
  Helm release (`topolvm` in namespace `topolvm-system`) first when the target is not listed.
- The Ansible playbook `k3s-maint/update-k3s-cluster.yaml` on rasppi5-01 does OS updates and
  reboots. It does not change the k3s version.

## Procedure

Run from this folder in Git Bash on the workstation. The scripts use the `lcms-admin` context for
changes and `ssh rasppi5-NN` with sudo.

```bash
V=v1.36.x+k3s1                                   # the target

./k3s-baseline.sh ../../../k3s-baseline          # 1. baseline, outside the repo
export BASELINE=../../../k3s-baseline
./k3s-gate.sh                                    # 2. everything healthy before starting

ssh rasppi5-03 "sudo k3s etcd-snapshot save --name pre-k3s-$V"     # 3. snapshot

for i in 02 03 04 05 06 07 08 09 10; do          # 4. fetch and verify the binary everywhere
  ssh rasppi5-$i "bash -s $V" < k3s-fetch.sh
done

for h in rasppi5-03 rasppi5-04 rasppi5-02; do    # 5. servers; the kube-vip leader last
  ./k3s-node-upgrade.sh $h $V k3s && ./k3s-gate.sh || break
done
./k3s-check.sh

for h in rasppi5-08 rasppi5-09 rasppi5-07 rasppi5-05 rasppi5-06 rasppi5-10; do   # 6. agents
  ./k3s-node-upgrade.sh $h $V k3s-node && ./k3s-gate.sh || break
done
./k3s-check.sh
```

`k3s-node-upgrade.sh` takes a fourth argument `reboot`: the node is restarted in place of the k3s
unit, while it is still drained. Use it when the new containerd must load a new default AppArmor
profile, which it does only when none of that name is loaded.

Check the kube-vip leader first (`kubectl -n kube-system get lease plndr-cp-lock`) and put that
server last. The agent order takes the redpanda-dev nodes (`-07`, `-08`, `-09`) before the
redpanda-prod nodes (`-05`, `-06`, `-10`).

What to expect:

- A server is Ready on the new version in under 30 seconds; an agent in about 10 seconds.
- Storage is node-local (topolvm, local-path). A drained Redpanda broker, Silo member or Loki pod
  waits for its own node to come back. The gate then takes 1.5 to 3.5 minutes per agent.
- The gate fails once in a while when Redpanda reports unhealthy for a moment as a broker rejoins.
  Run `./k3s-gate.sh` again; continue only when it passes.
- A scheduled job that runs during a drain can fail (seen: `monitoring/public-ip-watch`, when the
  Pushgateway was moving). The next run succeeds.
- Draining `rasppi5-05` can move all Traefik replicas at once.

After the last node, compare with the baseline: nodes and versions, running pod count, PVCs,
LoadBalancer addresses, workloads, StatefulSets complete, `rpk cluster health` on both Redpanda
clusters, ExternalSecrets and Certificates ready, the application namespaces, and the URLs of the
IngressRoutes.

Each node keeps the earlier binaries as `/usr/local/bin/k3s.<version>`. To put an agent back:
`sudo install -m 755 /usr/local/bin/k3s.<old version> /usr/local/bin/k3s && sudo systemctl restart k3s-node`.
Delete old binaries only with the owner's go-ahead.

## Join token

The token joins nodes to the cluster and encrypts the bootstrap data in etcd. **A snapshot can
only be restored with the token that was current when it was taken.**

| Where | File | Mode |
|---|---|---|
| Servers | `/var/lib/rancher/k3s/server/token` (written by k3s) | 600 root |
| Servers | `/etc/rancher/k3s/server-token`, read through `config.yaml.d/60-token-file.yaml` (`token-file:`) | 600 root |
| Agents | `/etc/rancher/k3s/agent-token`, read through `--token-file` in `k3s-node.service` | 600 root |
| `rasppi5-03` | `/var/lib/rancher/k3s/server/token.pre-rotation-homelab191`: the token used until 2026-12-08, for snapshots older than that | 600 root |

The owner keeps a copy of the current token in the password manager. Never print a token or put
it in a unit file, a repository or a ticket.

### Rotating it

Done on 2026-12-08. To do it again:

1. `./k3s-gate.sh`, then a snapshot: `ssh rasppi5-03 "sudo k3s etcd-snapshot save --name pre-token-rotation"`.
2. On one server, as root: keep a copy of `/var/lib/rancher/k3s/server/token` (mode 600), then
   `k3s token rotate --token "$(cat /var/lib/rancher/k3s/server/token)" --new-token "$(openssl rand -hex 24)"`
   with its output sent to a file that is removed afterwards. That server's `token` file now holds
   the new token.
3. On each server, one at a time: copy the new token into `/etc/rancher/k3s/server-token` over an
   SSH pipe (`ssh A 'sudo cat …/token' | ssh B 'sudo install -m 600 -o root -g root /dev/stdin /etc/rancher/k3s/server-token'`),
   restart `k3s`, wait for Ready, `./k3s-gate.sh`. Include the server where the rotation ran.
4. On each agent, one at a time: `./k3s-agent-token.sh rasppi5-NN`, then `./k3s-gate.sh`.
5. Take a snapshot again, and update the copy in the password manager.
6. Check that the old token is refused and the new one accepted, on a node as root, without
   printing either: `curl -sk -o /dev/null -w '%{http_code}' -u "node:<password part>" https://10.0.2.222:6443/v1-k3s/readyz`
   returns 401 for the old token and 200 for the new one.

Compare token files by `sha256sum` prefix only.

## History

- 2026-12-30 (HOMELAB-241): v1.35.11+k3s1 → v1.36.8+k3s1, in about 30 minutes, every node
  restarted while drained (`reboot`). Reason: containerd 2.3.8, whose default AppArmor profile
  allows signals inside a container on kernel 7.0.0-1024-raspi (containerd issue 14485). A node
  was Ready again 40 seconds to 3 minutes after its restart. etcd stayed on 3.6. Before it, the
  same day: TopoLVM 0.38.1 → 0.43.0 (chart 15.7.1 → 17.4.0, same values), because 0.38.1 listed
  Kubernetes 1.31 to 1.33 only. The new chart has no PVC webhook and no certificates of its own, and
  the controller removed the finalizer `topolvm.io/pvc` from the 73 claims by itself. The
  `topolvm-node` pods restart once or twice while `lvmd` on their node is replaced.
  Until this upgrade the nodes had a file `/etc/sysctl.d/90-apparmor-containerd-signals.conf` that
  set `kernel.apparmor_restrict_unprivileged_unconfined` to 0 as a stopgap (2026-12-30). It was
  removed from all nine nodes on 2026-12-31, after a test with the value at 1 showed no refused
  signal. The symptom, should it come back with another kernel or containerd: kernel log lines
  `apparmor="DENIED" operation="signal"` with `peer="cri-containerd.apparmor.d//&unconfined"`.
- 2026-12-08 (HOMELAB-192): v1.34.13+k3s1 → v1.35.11+k3s1 with the procedure above, in about 20
  minutes, no reboots and no pause. Reason: headroom. 1.34 is the lowest version Redpanda 26.3
  lists (1.34 to 1.37). etcd and containerd did not change version. Checked first: every node uses
  cgroups v2 (the 1.35 kubelet refuses v1) and none sets `--pod-infra-container-image` (removed in
  1.35).
- 2026-12-08 (HOMELAB-191): join token rotated after it was exposed in a session transcript. The
  token moved out of the world-readable `k3s-node.service` into root-only files.
- 2026-12-07 (HOMELAB-191): v1.32.13+k3s1 → v1.33.13+k3s2 → v1.34.13+k3s1, no reboots. Reason:
  Redpanda 26.2 lists Kubernetes 1.33 to 1.36 and 26.3 lists 1.34 to 1.37. Along the way:
  - The Traefik bundled with k3s was disabled (`disable: traefik` on the servers). It was a
    half-installed leftover; the 1.33 release would have retried its install with chart v40.
  - The servers' taint changed from `node-role.kubernetes.io/master` to
    `node-role.kubernetes.io/control-plane`, because k3s 1.34 removes the `master` toleration from
    its packaged add-ons.
  - etcd went from 3.5 to 3.6 in the first hop.
