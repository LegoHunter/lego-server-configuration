# redpanda-dev (as deployed)

These are the files that built the live `redpanda-dev` cluster, copied on 2026-11-07 from
`~sysadmin/redpanda/redpanda-dev/` on rasppi5-01 (HOMELAB-47). Until then they existed only there.
`redpanda-dev-cluster.yaml` matches the live `Redpanda` CR.

SANDBOX and DEV both use this cluster, with `sandbox-*` and `dev-*` topics. PROD has its own
cluster in `../redpanda-prod/`.

Known differences from what is deployed, and known issues:

- **The console password is not in the ConfigMap** (since 2026-12-07, HOMELAB-50). The console
  reads it from the `KAFKA_SASL_PASSWORD` environment variable, which comes from the
  `redpanda-users` Secret, as PROD does. Until then the live ConfigMap held it in plain text.
- **The superusers Secret is built from Infisical** (since 2026-12-07, HOMELAB-50).
  `redpanda-users-external-secrets.yaml` builds `redpanda-dev-superusers` from `admin_password`
  in Infisical Development `redpanda-dev-users`. Until then it was made by hand from a
  `superusers.txt` file on rasppi5-01.
- **Users were made by hand with `rpk`,** and so were the topics and ACLs until scripts took over:
  `05-dev-s3-events-topic.sh` and `06-dev-ingress-topics.sh` for DEV, `07-sandbox-ingress-topics.sh`
  for SANDBOX (HOMELAB-178). The commands in `../README.md` are historical and do not match the
  topics ingress uses today.
- **The console image is pinned** to v3.15.0 (since 2026-12-07, HOMELAB-49). Until then it ran
  `:latest`, so any restart could change its version.
- **The external-dns annotations do nothing.** No external-dns is deployed; DNS records are added
  by hand in Technitium (`redpanda-dev-0/1/2.dev.internal.legohunter.io` → 10.0.2.101/.102/.100).

## SANDBOX and DEV topics, users and ACLs (as of 2026-11-26)

**To add a topic:** add it to `07-sandbox-ingress-topics.sh` (SANDBOX) and `06-dev-ingress-topics.sh`
(DEV), and to `../redpanda-prod/05-redpanda-prod-users-and-topics.sh` (PROD), then run the script
with an admin context: `KUBE_CONTEXT=lcms-admin ./07-sandbox-ingress-topics.sh`. Each script is
safe to re-run: it leaves existing topics as they are and re-creating an ACL changes nothing.

- **Users:** `admin` (superuser), `devproducer`, `devconsumer` and `kubernetes-controller`.
  - The `admin` password is `admin_password` in Infisical Development `redpanda-dev-users`. It
    reaches the cluster as `redpanda-users.admin_password` and as the line in
    `redpanda-dev-superusers`.
  - **To rotate it,** change `admin_password` in Infisical. Both Secrets follow within a minute,
    and the broker sidecar (`--watch-users`) then sets the new password on the `admin` user; no
    `rpk` command and no broker restart are needed. Restart the console afterwards
    (`kubectl rollout restart deploy/redpanda-dev-console -n redpanda-dev`), because it reads the
    password only at start.
- **ACLs are per name (`LITERAL`), not prefixed.** Every new topic needs its own ACLs:
  - `devproducer`: write and describe on the topic;
  - `devconsumer`: read and describe on the topic and on `<topic>-group`.
- **Topics:**
  - `sandbox-s3-events`: 3 partitions. silo-dev's SANDBOX bucket events go here (minio-dev's until
    2026-11-08, HOMELAB-54); ingress consumes it as
    `sandbox-s3-events-group`.
  - `sandbox-upload-*`, `sandbox-delete-photo` and `sandbox-*-entry`: the routed topics. They were
    made by hand; `07-sandbox-ingress-topics.sh` now lists all of them with their partition counts.
  - `sandbox-upload-lego-wooden-toys-catalog` and `sandbox-lego-wooden-toys-catalog-entry`
    (HOMELAB-178, 3 partitions each): the load of LEGO's wooden toys catalog. The first receives the
    routed bucket event for a capture file, the second carries one message per catalog entry. DEV
    and PROD have the same pair with their own prefix.
  - `dev-s3-events` (HOMELAB-54, `05-dev-s3-events-topic.sh`) and the `dev-*` application topics
    (HOMELAB-57, `06-dev-ingress-topics.sh`), 3 partitions each.
  - `dev-test-topic`: a leftover test topic. Its consumer group has no ACL.
- **Retention:** the cluster default, 7 days.

**History**
- 2026-12-08 (HOMELAB-179): the unused topic `dev-photo-upload-entry` and its 6 ACLs were deleted. No
  code in ingress produced to it or consumed from it; it held no messages and had no consumer group.
  SANDBOX had no topic, ACL or group by that name.
- 2026-12-07 (HOMELAB-49): brokers upgraded from v26.1.21 to v26.2.8, the move to the 26.2 feature
  release. The upgrade finalized by itself once the last broker restarted, so the cluster cannot go
  back to 26.1. Dev is the test of 26.2 on Kubernetes 1.32, before PROD follows.
- 2026-12-07 (HOMELAB-49): brokers upgraded from v26.1.6 to v26.1.21, one at a time, in about
  two minutes. The image tag is now pinned in `redpanda-dev-cluster.yaml`; before, the cluster
  followed the operator's default version. Continuous balancing is off (`partition_autobalancing_mode:
  node_add`, `core_balancing_continuous: false`), because it needs an enterprise licence.
- 2026-12-07 (HOMELAB-50): the `admin` password was rotated to a new one held in Infisical.
  `redpanda-dev-superusers` became an ExternalSecret and the console moved to
  `KAFKA_SASL_PASSWORD`. The old password is refused, and the brokers did not restart.
- 2026-11-26 (HOMELAB-178): the two wooden toys catalog topics and their ACLs were created in
  SANDBOX and DEV with the scripts. Before the run, every existing `sandbox-*` topic already had
  exactly the ACLs `07-sandbox-ingress-topics.sh` creates, so the run changed nothing for them.
- 2026-11-08 (HOMELAB-53): `sandbox-minio-s3-events` was renamed `sandbox-s3-events`. The new topic
  and its ACLs were created, minio-dev was switched over, and then the old topic, its group and its
  6 ACLs were deleted.

Creating a topic, e.g.:

```bash
# in redpanda-dev-0 (container redpanda); the admin password goes in on stdin as RPK_PASS
rpk topic create <topic> -p 3 -r 3 -X user=admin -X sasl.mechanism=SCRAM-SHA-512
rpk security acl create --allow-principal User:devproducer --operation write,describe --topic <topic> ...
rpk security acl create --allow-principal User:devconsumer --operation read,describe --topic <topic> ...
rpk security acl create --allow-principal User:devconsumer --operation read,describe --group <topic>-group ...
```
