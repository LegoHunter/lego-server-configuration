# redpanda-prod

The dedicated PROD Redpanda cluster (HOMELAB-47). SANDBOX and DEV share `redpanda-dev`
(see `../redpanda-dev/`), using `sandbox-*` and `dev-*` topics.

| | |
|---|---|
| Brokers | 3 on rasppi5-05, -06 and -10, one per node |
| Per broker | 1 CPU / 2.5 GiB (limits, the same as dev), 100 GiB topolvm disk |
| Retention | 30 days; replication factor 3 |
| Kafka in-cluster | `redpanda-prod-{0,1,2}.redpanda-prod.redpanda-prod.svc.cluster.local:9092`, SASL SCRAM-SHA-512, no TLS |
| Kafka external | `redpanda-prod-{0,1,2}.prod.internal.legohunter.io:31092`, SASL plus Let's Encrypt TLS |
| Console | https://console.redpanda.prod.internal.legohunter.io/overview |
| Users | `admin` (superuser), `prodproducer`, `prodconsumer` |
| Secrets | Infisical **Production**, secret `redpanda-prod-users`, read through `infisical-prod-cluster-secret-store` |

The operator (`redpanda-controller`, namespace `redpanda-operator`, see `../operator/`) manages Redpanda
clusters in every namespace, so it manages this one as well; nothing new is installed.

## Before you start

1. **Infisical:** in project `legohunter.io`, environment **Production**, path `/`, add the
   secret **`redpanda-prod-users`** whose value is JSON:
   ```json
   {"admin_password": "<new>", "prodproducer_password": "<new>", "prodconsumer_password": "<new>"}
   ```
   Use new, strong passwords; do not reuse dev's.
2. **Technitium DNS:** add `console.redpanda.prod.internal.legohunter.io` → `10.0.2.80` (Traefik).
   The broker records come later, in step 6.

## Commissioning steps

Each step is applied with `lcms-admin`, on the owner's authorization.

| # | Command | Check |
|---|---|---|
| 0 | `kubectl apply --dry-run=server -f 01-… -f 02-… -f 03-… -f 04-…` | The server validates the Redpanda CR fields; nothing is changed |
| 1 | `kubectl apply -f 01-redpanda-prod-namespace.yaml` | `kubectl get ns redpanda-prod` |
| 2 | `kubectl apply -f 02-redpanda-prod-ip-pool.yaml` | `kubectl get ipaddresspool -n metallb-system` |
| 3 | `kubectl apply -f 03-redpanda-prod-external-secrets.yaml` | Both ExternalSecrets show `SecretSynced`; `redpanda-users` has 3 keys and `redpanda-prod-superusers` has `superusers.txt` (check key names only) |
| 4 | `kubectl apply -f 04-redpanda-prod-cluster.yaml` | The `redpanda-prod` CR is Ready; pods 0–2 are Running on 05/06/10 (`-o wide`); 3 PVCs of 100Gi; the external cert is Ready |
| 5 | `./05-redpanda-prod-users-and-topics.sh` | The script's final listing shows 3 users, 13 `prod-*` topics and the prefixed ACLs |
| 6 | `kubectl get svc -n redpanda-prod -l repdanda.com/type=loadbalancer` | Read which IP each `lb-redpanda-prod-N` got, then add `redpanda-prod-N.prod.internal.legohunter.io` → that IP in Technitium |
| 7 | `kubectl apply -f redpanda-prod-console/console.yaml` | The certificate is Ready, and the console URL loads and shows 3 brokers |

(`repdanda.com/type` is the operator's own misspelling of the label.)

**Commissioned 2026-11-07:** v26.1.17. Brokers 0/1/2 are on rasppi5-10/06/05 and got
10.0.2.110/.111/.112. Health is good, retention is 30 days, RF is 3, and the external certificate
is Let's Encrypt `prod.internal.legohunter.io` plus its wildcard.
Step 5 created 2 users, 12 topics (RF 3; upload-photo has 12 partitions) and 6 prefixed ACLs.
Re-running it changes nothing. Both users log in, and prodconsumer is refused when it tries to
create a topic. Step 7: the console (v3.14.0) connects as admin, sees 3 brokers and 13 topics, and
serves its own Let's Encrypt certificate.

**Topics added 2026-12-07 (HOMELAB-178):** `prod-upload-lego-wooden-toys-catalog` and
`prod-lego-wooden-toys-catalog-entry` (3 partitions each, replication factor 3), by re-running step
5. They had been in the script since HOMELAB-178 but the script had not been run against PROD. The
cluster now has 14 `prod-*` topics; users and ACLs did not change.

**Topic removed 2026-12-08 (HOMELAB-179):** `prod-photo-upload-entry`, which no code in ingress
produced to or consumed from. It held no messages and had no consumer group. The cluster now has 13
`prod-*` topics; users and ACLs did not change.

**Upgraded 2026-12-07 (HOMELAB-49):** v26.1.17 to v26.1.21 and then to v26.2.8, each as a rolling
upgrade, one broker at a time, in about two minutes. Continuous balancing was switched off first
(`partition_autobalancing_mode: node_add`, `core_balancing_continuous: false`), because it needs an
enterprise licence and blocks a feature-release upgrade. The 26.2 upgrade finalized by itself, so
the cluster cannot go back to 26.1. The console went from v3.14.0 to v3.15.0.

**Traefik gotcha:** Traefik runs with `--providers.kubernetescrd.ingressClass=traefik`, so every
IngressRoute needs the annotation `kubernetes.io/ingress.class: traefik`. Without it, the route is
ignored and Traefik serves its default self-signed certificate.

After step 4, check the operator's chosen values:
- `kubectl get sts -n redpanda-prod redpanda-prod -o jsonpath='{.spec.template.spec.affinity}'`
  should show the node affinity (05/06/10) and the operator's default one-broker-per-node
  anti-affinity.
- `rpk cluster config get log_retention_ms` (run in a broker) should print `2592000000`.

## Not like dev, on purpose

- **No hand-made Secrets.** The superusers Secret is built by ExternalSecrets from Infisical. Dev
  used `superusers.txt` on rasppi5-01 until 2026-12-07 and now does the same (HOMELAB-50).
- **The console password is not in a ConfigMap.** It comes from the `KAFKA_SASL_PASSWORD`
  environment variable. Dev's console has done the same since 2026-12-07.
- **Pinned, newer images** at the time: Redpanda `v26.1.17` and console `v3.14.0`, while dev ran
  v26.1.6 and console `:latest`. Since 2026-12-07 both clusters run the same pinned versions:
  Redpanda v26.2.8 and console v3.15.0 (HOMELAB-49).
- **No external-dns annotation.** DNS records are added by hand in Technitium.
- **Users, topics and ACLs are scripted.** Dev's exist only in the broker.
