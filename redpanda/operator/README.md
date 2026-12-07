# Redpanda operator

One operator manages every `Redpanda` cluster in the Kubernetes cluster: `redpanda-dev`
(SANDBOX and DEV) and `redpanda-prod`.

| | |
|---|---|
| Helm release | `redpanda-controller`, namespace `redpanda-operator` |
| Chart | `redpanda/operator` from `https://charts.redpanda.com` |
| Version | 26.1.3, installed 2026-04-28 (revision 1) |
| Values | `values.yaml` (only `crds.enabled: true`) |

## Upgrading

```bash
helm repo add redpanda https://charts.redpanda.com && helm repo update
helm --kube-context lcms-admin upgrade redpanda-controller redpanda/operator \
  --namespace redpanda-operator --version <chart version> -f values.yaml
kubectl --context lcms-admin -n redpanda-operator rollout status deployment/redpanda-controller-operator
```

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
