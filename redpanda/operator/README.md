# Redpanda operator

One operator manages every `Redpanda` cluster in the Kubernetes cluster: `redpanda-dev`
(SANDBOX and DEV) and `redpanda-prod`.

| | |
|---|---|
| Helm release | `redpanda-controller`, namespace `redpanda-operator` |
| Chart | `operator` from `https://charts.redpanda.com` |
| Version | 26.2.7 since 2026-12-07 (revision 3). Installed as 26.1.3 on 2026-04-28. |
| Values | `values.yaml`: `crds.enabled: true` and `telemetry.enabled: false` |

## Upgrading

```bash
# Run this from this folder. --repo names the chart repository directly: with a local repository
# alias, "redpanda/operator" also matches this folder's path from the repo root, and Helm then
# looks for a chart on disk.
helm --kube-context lcms-admin upgrade redpanda-controller operator \
  --repo https://charts.redpanda.com \
  --namespace redpanda-operator --version <chart version> -f values.yaml
kubectl --context lcms-admin -n redpanda-operator rollout status deployment/redpanda-controller-operator
```

Add `--dry-run=server` first to see what the chart would change. A pre-upgrade Job in the chart
updates the CRDs (`crds.enabled: true`).

Before you upgrade, know that:

- **Every operator upgrade restarts the brokers of both clusters, PROD included.** The sidecar
  container in each broker pod runs the operator's image, so a new operator version changes the
  pod template. The operator restarts one broker at a time and waits for the cluster to be healthy.
- **A cluster without `image.tag` follows the operator's default Redpanda version**
  (`--redpanda-tag`). Keep `spec.clusterSpec.image.tag` set in both `Redpanda` CRs, so an operator
  upgrade never changes the broker version by itself.
- **An operator supports its own Redpanda feature release and one above and one below.** Upgrade
  the operator before moving the brokers to a new feature release.
- **Redpanda refuses a feature-release upgrade while enterprise features are in use without a
  licence.** `rpk cluster license info` must show no violation first.

## After an upgrade

- Each broker pod's `sidecar` container runs the new operator image, and the `redpanda` container
  still runs the version in the CR.
- Both `Redpanda` CRs return to Ready, Healthy and Stable. The `Healthy` condition can stay
  `False` for about three minutes after the last broker restarts, although `rpk cluster health`
  already reports healthy; the operator refreshes it on its next pass.
- `rpk cluster health` shows no leaderless or under-replicated partitions.

## History

- 2026-12-07 (HOMELAB-49): 26.1.15 to 26.2.7, with telemetry switched off. The 8 CRDs were updated
  and a ninth, `pipelines.cluster.redpanda.com`, was added. Both clusters restarted one broker at a
  time, in about three minutes, with their brokers still on v26.1.21. The cluster runs Kubernetes
  1.32; the 26.2 notes list 1.33 to 1.36, and 26.2 operators with 26.1 brokers on 1.32.
- 2026-12-07 (HOMELAB-49): 26.1.3 to 26.1.15. All 8 CRDs were updated. Both clusters restarted one
  broker at a time and were done in about two minutes; pods stayed on their nodes and the
  LoadBalancer addresses did not change.

## A caution for `rpk` checks in a broker pod

Do not start an `rpk topic consume` that waits for messages through `kubectl exec`. The broker
container does not allow `kill`, so `timeout` cannot stop it and it stays until the pod restarts.
Give `consume` a fixed count of messages that already exist (`-n <count>`).
