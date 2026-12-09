# silo-logs

The S3 store behind **Loki** (HOMELAB-58). It replaces the MinIO tenant `monitoring/minio-loki`,
whose server and operator are archived upstream, and with it the last MinIO software in the
cluster. It follows the silo-dev pattern (`../silo-dev/`).

| | |
|---|---|
| Namespace | `monitoring`, beside Loki (owner decision 2026-12-08). Helm release `silo-logs` |
| Servers | 4 on rasppi5-05, -06, -07, -09, one per node: the nodes minio-loki ran on |
| Drives | 4 × 10Gi topolvm per server: 160 GiB raw, about 120 GiB usable (EC:4). minio-loki used 11 GiB of its 320 GiB raw on 2026-12-08 |
| Memory | request 512Mi, limit 1Gi per server |
| S3 in-cluster | `http://silo-logs.monitoring.svc.cluster.local:9000` |
| S3 external, console | none: no Traefik route, no DNS name. Console: `kubectl port-forward -n monitoring svc/silo-logs-console 9001:9001` |
| Bucket | `loki-logs` |
| Users | root (Infisical Global `silo-logs-root`); `loki` (Infisical Global `silo-logs-loki`, that bucket only) |
| Client | Loki only (`../../grafana/loki/loki-values.yaml`) |
| Chart | `helm/silo` from github.com/pgsty/silo at tag `RELEASE.2026-10-26T00-00-00Z` (chart 7.0.3), the same as silo-dev and silo-prod |

**Owner decisions (2026-12-08):**
- a dedicated store for logs, not a bucket on silo-dev or silo-prod: Loki holds the logs of every
  environment, PROD included, and they stay apart from application data;
- it lives in the namespace `monitoring`;
- the logs already in minio-loki are copied, not discarded.

## What Loki is, as found on 2026-12-08

- Helm release `loki`, chart `grafana/loki` 6.44.0, mode SimpleScalable: `loki-write` (1),
  `loki-read` (1), `loki-backend` (3), gateway, two memcached caches, canary. Alloy ships the logs.
- Index `tsdb`, schema v13, since 2026-10-01. Retention 30 days; 7 for `services-sandbox`, 14 for
  `services-dev`, 60 for `services-prod`.
- It read its S3 key from a hand-made Secret, `loki-minio-s3-credentials`. The tenant `minio-loki`
  is the Helm release `minio-loki` in `monitoring`; the operator is the Helm release `operator` in
  `minio-operator` (chart 7.1.1).
- The values file in this repository was older than the running release. `loki-values.yaml` is now
  the recovered live values, changed only for silo-logs and for memberlist (see that file).

## Before you start (owner)

**Infisical**, project `legohunter.io`, environment **Global**, path `/`:

- `silo-logs-root`: `{"root_user": "<not minio/admin>", "root_password": "<long random>"}`.
  **No spaces in either value:** the chart's setup job expands them unquoted.
- `silo-logs-loki`: `{"access_key": "loki", "secret_key": "<long random, letters and digits, 32 or more>"}`

**DNS:** nothing to add.

## Commissioning and cutover

Each step is applied with `lcms-admin`, on the owner's authorization. Paths are relative to this
folder.

| # | Command | Check |
|---|---|---|
| 0 | `kubectl apply --dry-run=server -f 01-… -f 03-…`, and `helm upgrade --install silo-logs <chart> -n monitoring -f 02-silo-logs-values.yaml --dry-run=server` | Nothing changes; the server accepts everything |
| 1 | `kubectl apply -f 01-silo-logs-external-secrets.yaml` | The three ExternalSecrets show `SecretSynced` (names only) |
| 2 | `git clone --depth 1 --branch RELEASE.2026-10-26T00-00-00Z https://github.com/pgsty/silo`, then `helm upgrade --install silo-logs silo/helm/silo -n monitoring -f 02-silo-logs-values.yaml` | 4 pods Running on 05/06/07/09; 16 PVCs of 10Gi; 16/16 drives online; bucket `loki-logs`, user `loki`, policy `loki` |
| 3 | Bulk copy, Loki still running: `kubectl apply -f 03-silo-logs-copy-from-minio-loki.yaml`, wait for the Job, read its log | The Job completes. Source and destination `mc du` are close; they cannot match exactly while Loki writes |
| 4a | **Cutover starts: stop Loki.** `kubectl scale statefulset/loki-write statefulset/loki-backend deployment/loki-read -n monitoring --replicas=0` | No `loki-write`, `loki-backend` or `loki-read` pod is left. Nothing writes to minio-loki any more |
| 4b | Final copy: `kubectl delete job silo-logs-copy -n monitoring`, apply `03-…` again, wait, read the log | Source and destination `mc du` sizes match, and the destination has at least as many objects (see the lesson in the commissioning record) |
| 4c | Switch Loki: `helm upgrade loki grafana/loki -n monitoring --version 6.44.0 -f ../../grafana/loki/loki-values.yaml` | The upgrade also brings the replicas back. All Loki pods Running and Ready |
| 5 | Checks | See below |

**During step 4 Loki is down**, for as long as the final copy and the pod start take (minutes).
Grafana log queries fail. Alloy keeps retrying and delivers what it buffered once Loki is back;
lines beyond its retry window are lost. Keep the window short and do not run it during an incident.

**Unflushed logs are not lost by stopping `loki-write`.** Its write-ahead log is on the volume
`data-loki-write-0`, which stays. On restart it replays the log and flushes those chunks to the
new store.

### Step 5: checks after the switch

1. Every pod sees the whole ring: `kubectl port-forward` to a backend pod, `/memberlist` lists all
   five members and `/ring` shows `loki-write-0` ACTIVE. (How: the 2026-11-08 comment on HOMELAB-58.)
2. Loki's logs show no S3 error: `kubectl logs -n monitoring loki-write-0 | grep -i -E "s3|error"`.
3. The canary is healthy: `loki-canary` pods log no missing entries after a few minutes.
4. In Grafana, a query over the last 15 minutes returns new lines, and a query over a day from
   before the switch returns the copied history.
5. New objects appear in silo-logs: the bucket's size in `mc du` grows after the first flush.
6. The rendered configuration names silo-logs and holds no credential:
   `kubectl get cm loki -n monitoring -o jsonpath='{.data.config\.yaml}' | grep -E "endpoint|access_key"`.

**Rollback** (while minio-loki still exists): `helm rollback loki <previous revision> -n monitoring`.
Lines written to silo-logs since the switch stay there and are not visible after a rollback.

## Retiring minio-loki and the operator

Only after Loki has run on silo-logs for at least a day, so the compactor has applied retention
there once, and on the owner's go-ahead.

| # | Command | Check |
|---|---|---|
| R1 | `kubectl delete job silo-logs-copy -n monitoring` (if still there); `kubectl delete ingressroute minio-loki-api minio-loki-console -n monitoring`; `kubectl delete certificate minio-loki-tls -n monitoring`, then its Secret `minio-loki-tls` | The two routes and the certificate are gone |
| R2 | `helm uninstall minio-loki -n monitoring`, then the volumes it leaves behind: `kubectl delete pvc -n monitoring -l v1.min.io/tenant=minio-loki` | No `minio-loki` pod, Service or StatefulSet; the 16 PVCs and their PVs (reclaim `Delete`) are gone and 80Gi of topolvm space per node is free again |
| R3 | `kubectl delete secret loki-minio-s3-credentials myminio-env-configuration -n monitoring` (and any other Secret named for the tenant; list names first) | No MinIO credential is left in `monitoring` |
| R4 | The operator: `kubectl get tenants -A` must list nothing. Then `helm uninstall operator -n minio-operator`, `kubectl delete namespace minio-operator`, `kubectl delete crd tenants.minio.min.io policybindings.sts.min.io` | No pod in `minio-operator`; no `min.io` CRD; no `minio-operator` ClusterRole or ClusterRoleBinding |
| R5 | Owner: remove the Technitium A record `console.minio.loki.internal.legohunter.io`. Remove the Infisical entries that held minio-loki's credentials, if any | The name no longer resolves |
| R6 | Final check: `kubectl get pods -A -o jsonpath='{..image}' \| tr ' ' '\n' \| grep -i minio` | Nothing. No MinIO server or operator image runs in the cluster |

`api.minio.loki.internal.legohunter.io` had a route but never a DNS record of its own.

## Commissioning record

2026-12-08 (evening, US Eastern; 2026-12-09 01:30 to 01:50 UTC), on the owner's authorization for steps 0 to 5:
- **Step 0:** the server accepted everything. The Loki dry run changed only the endpoint (two places) and added `rejoin_interval: 1m` under memberlist.
- **Step 1:** the three ExternalSecrets synced once the owner had created the two Infisical Global entries.
- **Step 2:** `silo-logs` installed (Helm revision 1). 4 pods Running on rasppi5-06/07/05/09; 16 PVCs of 10Gi.
- **Step 3, bulk copy:** 2.75 GiB transferred in 6m56s. Source 2.8 GiB, 60,761 objects; destination 2.8 GiB, 60,774 objects.
- **Step 4, cutover:**
  - **4a:** Loki's write, backend and read pods stopped at 01:43 UTC.
  - **4b:** the final copy transferred 2.37 MiB in 30 s. Source 60,761 objects, destination 60,789. The sizes match (2.8 GiB); the counts do not, see the lesson below.
  - **4c:** Loki upgraded to Helm revision 5; all pods Ready at 01:45 UTC. Loki was down for about two and a half minutes.
- **Step 5, checks:**
  - every pod's `/memberlist` lists 5 members; the ring shows `loki-write-0` ACTIVE;
  - `loki-write-0` replayed its write-ahead log without errors;
  - no error is logged after the first minutes (the startup errors were "empty ring" and cancelled requests while the pods started);
  - the canary reports nothing missing;
  - through the gateway, tenant `legohunter.io`: new lines arrive for every namespace, and one-hour windows 3 and 20 days back return about 125,000 and 122,000 lines (copied history);
  - the compactor ran on silo-logs and new index tables were uploaded;
  - the ConfigMap names silo-logs and holds only the `${LOKI_S3_�}` placeholders.
- **Not done yet:** R1 to R6. minio-loki and the operator still run, unused. Rollback target: Loki Helm revision 4.
- **Lesson:** the object counts cannot match exactly, even with Loki stopped. The compactor replaced index files on minio-loki between the two copies, and `mc mirror` without `--remove` keeps the replaced files on silo-logs (28 extra objects). They are harmless: the chunks they name were copied too, and the compactor on silo-logs merges them. Step 4b's check is "sizes match and the destination has at least as many objects".

## Notes

- **Growth.** Add a second pool at about 70% full; Silo does not grow by enlarging drives. Loki's
  retention keeps the bucket bounded; PROD logs (60 days) are the part that will grow.
- **Rotating Loki's key.** The chart's job leaves an existing user's key alone: change `secret_key`
  in Infisical, wait for both Secrets to sync, `mc admin user remove mysilo loki`, run the silo-logs
  Helm upgrade again (the job creates the user with the new key), then restart Loki's write, read
  and backend pods so they read the new value.
- **A change to `policies:`, `users:` or `buckets:` restarts the four servers,** one at a time, as
  in silo-dev (`../silo-dev/README.md`).
- **Client image.** `pgsty/mc`; the chart's jobs register the target as `mysilo`. The image has no
  `grep`, `sed` or `tail`.
