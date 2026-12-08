# Host metrics for rasppi5-01

rasppi5-01 (`10.0.2.51`) runs the MySQL server every LCMS environment depends on and is the
administration host. It is not a Kubernetes node, so the node-exporter DaemonSet in `monitoring`
does not cover it. Since HOMELAB-123 it runs its own node_exporter, and the cluster's Prometheus
reads it.

| Part | Where |
|---|---|
| node_exporter on the host | `install-node-exporter.sh` (this folder). Ubuntu's `prometheus-node-exporter` package as a systemd service, port 9100. |
| Scrape job | `rasppi5-01-node-exporter` in `../prometheus-values.yaml`. Its series carry `job="rasppi5-01-node-exporter"` and `node="rasppi5-01"`. |
| Alert rules | Group `rasppi5-01-host` in `../prometheus-alerting-values.yaml`. |
| Dashboard | `../../grafana/grafana/dashboards/rasppi5-01-host.json` ("rasppi5-01 - MySQL host"), imported by hand. |

Decisions (owner, 2026-12-08): node_exporter as a systemd service is accepted here, because the
host cannot be measured from inside the cluster. Host metrics only; MySQL's own metrics
(mysqld_exporter) are not part of this.

## What is measured

The default node_exporter collectors: CPU, load, memory, filesystems, disk I/O, network,
temperature. In addition the systemd collector, limited to `mysql.service`, which gives
`node_systemd_unit_state{name="mysql.service"}`.

MySQL's data directory (`/var/lib/mysql`) and its binary logs (`/var/lib/mysql/binlog`, kept 30
days) are on the root filesystem, so the disk alerts watch `mountpoint="/"`.

The metrics are served without a password on port 9100 to the home network. They hold no secret,
but they do describe the host (mounts, interfaces, kernel).

## Alerts

All go to Pushover through Alertmanager, like every other alert (`../README.md`).

| Alert | Severity | Fires when | What to do |
|---|---|---|---|
| `MysqlHostDiskSpaceLow` | warning | `/` has less than 15% free for 15 minutes | [The disk is filling up](#the-disk-is-filling-up) |
| `MysqlHostDiskSpaceCritical` | critical | `/` has less than 5% free for 5 minutes | [The disk is filling up](#the-disk-is-filling-up), now |
| `MysqlHostMetricsDown` | critical | Prometheus cannot read the host's metrics for 3 minutes | [The host is not reporting](#the-host-is-not-reporting) |
| `MysqlHostMemoryLow` | warning | Less than 10% of memory is available for 5 minutes | [Memory is low](#memory-is-low) |
| `MysqlServiceDown` | critical | systemd reports `mysql.service` not active for 2 minutes | [MySQL is not running](#mysql-is-not-running) |

`MysqlServiceDown` needs the host to be reporting. When the whole host is down, only
`MysqlHostMetricsDown` fires.

**Known gap:** Prometheus runs in the cluster, so none of these fire while the cluster or
Prometheus itself is down.

## Runbook

### The disk is filling up

```
ssh rasppi5-01
df -h /
sudo du -xh --max-depth=2 /var/lib/mysql | sort -h | tail -15
sudo du -xh --max-depth=1 /var /home | sort -h | tail -15
```

- **Binary logs** (`/var/lib/mysql/binlog.*`) are kept 30 days and are removed by MySQL itself. If
  they are the bulk, shorten the time with `SET PERSIST binlog_expire_logs_seconds = …` or remove
  old ones with `PURGE BINARY LOGS BEFORE '…'`. Never delete binlog files by hand: MySQL's index
  would still name them. Purged logs can no longer be used to recover deleted rows.
- **A schema** that has grown: find the tables with
  `SELECT table_schema, table_name, data_length + index_length FROM information_schema.tables ORDER BY 3 DESC LIMIT 20;`
- **Something else** under `/var` or `/home`: logs, downloads, old backups.

MySQL stops accepting writes when the disk is full, and every environment stops with it.

### The host is not reporting

1. Is the host up? `ping 10.0.2.51`, `ssh rasppi5-01`.
2. If it is up, is MySQL reachable (port 3306)? The services' own errors will say so too.
3. Is node_exporter running?
   ```
   ssh rasppi5-01 'systemctl status prometheus-node-exporter --no-pager; curl -s http://127.0.0.1:9100/metrics | head -3'
   ```
   Start it with `sudo systemctl restart prometheus-node-exporter`, or re-run the install script.
4. If the host answers on 9100 but Prometheus shows the target down, look at the target's error on
   the Prometheus Targets page (job `rasppi5-01-node-exporter`).

### Memory is low

```
ssh rasppi5-01 'free -h; ps -eo pid,user,rss,comm --sort=-rss | head -15'
```

MySQL (`mysqld`) is normally the largest process. A different process at the top is the thing to
look at.

### MySQL is not running

```
ssh rasppi5-01
systemctl status mysql.service --no-pager
sudo journalctl -u mysql.service -n 100 --no-pager
sudo tail -n 100 /var/log/mysql/error.log
sudo systemctl start mysql.service
```

A full disk is a common reason for MySQL to stop: check `df -h /` first.

## Install

### 1. node_exporter on rasppi5-01

```
ssh rasppi5-01 'bash -s' < prometheus/rasppi5-01-node-exporter/install-node-exporter.sh
```

The script installs the package without its recommended extras, writes
`/etc/default/prometheus-node-exporter`, restarts the service and checks that the wanted metrics
are served. `DRY_RUN=1` prints what it would do. It is safe to re-run.

### 2. Scrape job and alert rules

The Helm upgrade from `../README.md`, "Deploy", step 4:

```
helm upgrade prometheus prometheus-community/prometheus -n monitoring --version 29.1.0 \
  -f prometheus/prometheus-values.yaml -f prometheus/prometheus-alerting-values.yaml
```

Check: on the Prometheus Targets page the job `rasppi5-01-node-exporter` is UP, and the Alerts page
lists the five `rasppi5-01-host` rules as inactive.

### 3. Dashboard

Import `grafana/grafana/dashboards/rasppi5-01-host.json` in Grafana (Dashboards > New > Import) and
choose the Prometheus data source. See `../../grafana/README.md`, "Dashboards".

## Test

**The disk alert, end to end.** Lower the bar instead of filling the disk: deploy once with the
critical rule's threshold raised above the current free share, wait for the message, and deploy the
real values again.

```
# 1. Temporary: fire when less than 99.9% is free, after 1 minute.
helm upgrade prometheus prometheus-community/prometheus -n monitoring --version 29.1.0 \
  -f prometheus/prometheus-values.yaml -f prometheus/prometheus-alerting-values.yaml \
  -f <a file that repeats the whole serverFiles.alerting_rules.yml with that one rule changed>
# 2. Expect the Pushover message "The MySQL host's disk is almost full" within about 3 minutes.
# 3. Deploy the real values again (the command under Install, step 2).
#    Expect "Resolved: The MySQL host's disk is almost full" a few minutes later.
```

Helm replaces a list as a whole, so the temporary file has to hold every rule group, not just the
changed rule. The simplest way is a copy of `prometheus-alerting-values.yaml` with the two numbers
changed, kept outside the repository.

**The other alerts** are not tested by breaking the host. `MysqlHostMetricsDown` can be tested
without touching MySQL: `sudo systemctl stop prometheus-node-exporter` on rasppi5-01, wait for the
message (about 4 minutes), and start it again.

## Remove

```
ssh rasppi5-01 'sudo apt purge prometheus-node-exporter'
```

Then take the scrape job and the `rasppi5-01-host` rule group out of the values files and run the
Helm upgrade.
