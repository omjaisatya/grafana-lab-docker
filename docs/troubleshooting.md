# SRE Troubleshooting Guide: Grafana Upgrades, Migrations & Disaster Recovery

## 1. Quick Emergency Diagnostic Commands

```bash
# Check running container status and health
docker compose ps

# Follow live Grafana logs
docker compose logs -f grafana

# Inspect recent container exit reason
docker inspect --format='{{json .State}}' grafana | jq

# Check HTTP health endpoint
curl -s http://localhost:3000/api/health | jq

# Verify SQLite database B-tree integrity
./scripts/verify-backup.sh
```

## 2. Common Failure Scenarios & Standard Operating Procedures

### Scenario 1: Migration Crash Loop After Major Version Upgrade

* **Symptoms:** Container restarts continuously. `docker compose logs grafana` shows:

  ```txt
  logger=migrator level=error msg="Migration failed" error="attempt to write a readonly database"
  ```

  or schema migration syntax errors.
* **Root Cause:**
  1. File permission mismatch on `/var/lib/grafana/grafana.db` (must be owned by UID `472:0`).
  2. Incompatible migration from skipping intermediate versions.
* **Resolution (Immediate Rollback):**
  Do not attempt manual SQL patches on a live migration failure. Execute the automated rollback engine:

  ```bash
  ./scripts/rollback.sh
  ```

  This halts Grafana 13, restores the pre-upgrade `grafana.db` binary snapshot into the volume, reverts the image tag in `docker-compose.yml` to `12.4.15`, and boots Grafana 12 cleanly.

### Scenario 2: Naive Downgrade Failure ("Attempt to write a readonly database")

* **Symptoms:** Operator downgraded the Docker image tag from `13.x` back to `12.x` without restoring the pre-upgrade database. Grafana 12 crashes on boot.
* **Root Cause:**
  Grafana 13 applied forward-only schema migrations and initialized Unified Dashboard Storage tables. Grafana 12 cannot parse the v13 schema.
* **Resolution:**
  Never run Grafana 12 against a migrated v13 database. Restore the pre-upgrade SQLite snapshot:

  ```bash
  ./scripts/restore.sh --production backups/grafana_backup_<PRE_UPGRADE_TIMESTAMP>.tar.gz
  ```

### Scenario 3: Alert Group Interval Not Divisible by 10s

* **Symptoms:** Grafana 12/13 fails to start with:

  ```txt
  logger=provisioning level=error msg="Failed to provision alerting" error="alert rules: invalid alert rule: interval (15s) should be non-zero and divided exactly by scheduler interval: 10"
  ```

* **Root Cause:**
  Grafana 12+ unified alerting engine has a base scheduler tick of 10 seconds. All alert rule group intervals must be exact multiples of 10s (`10s`, `20s`, `30s`, `60s`).
* **Resolution:**
  Edit `grafana/provisioning/alerting/alerting.yml` and adjust `interval: 30s` (or `60s`), then restart Grafana.

### Scenario 4: Plugin Incompatibility or Failed Plugin Loading

* **Symptoms:** Dashboards load with "Panel plugin not found" or Grafana logs show plugin initialization errors.
* **Root Cause:**
  A plugin compiled for an older Grafana SDK or relying on legacy AngularJS code is incompatible with Grafana 13.
* **Resolution:**
  1. Inspect `/var/lib/grafana/plugins` inside the container.
  2. Upgrade the plugin via Grafana CLI:

     ```bash
     docker compose exec grafana grafana-cli plugins update <plugin-id>
     docker compose restart grafana
     ```

  3. Or temporarily remove the incompatible plugin from the volume.

### Scenario 5: Port Collision on Host

* **Symptoms:** `Bind for 0.0.0.0:3000 failed: port is already allocated`.
* **Resolution:**
  1. Find the conflicting process: `sudo ss -tulpn | grep :3000`
  2. Change `GRAFANA_PORT=3001` in `.env` without modifying `docker-compose.yml`.
  3. Relaunch: `docker compose up -d`

## 3. Recovery Time Objective (RTO) & Metrics

| Operation | Typical Duration | SRE Notes |
| :--- | :---: | :--- |
| **Cold Backup (`backup.sh`)** | **~2 to 3 seconds** | Gracefully stops container, copies SQLite snapshot, immediately restarts. |
| **Backup Verification (`verify-backup.sh`)** | **~1 second** | Runs SHA256 audit and SQLite B-tree integrity check. |
| **Sandbox Restore Test (`restore.sh --test`)** | **~6 seconds** | Spawns isolated test container on port 3005; zero production impact. |
| **Production Upgrade (`upgrade.sh`)** | **~5 to 8 seconds** | Pre-pulled image recreates container; schema migrations apply in <1.5s. |
| **Disaster Recovery Rollback (`rollback.sh`)** | **~6 to 9 seconds** | Restores pre-upgrade binary database, reverts compose tag, verifies APIs. |

## 4. Production SRE Maintenance Window Best Practices

1. **Pre-Maintenance Phase:**
   * Pre-pull all target container images days in advance.
   * Run the upgrade dry-run in an isolated sandbox (`scripts/restore.sh --test`).
   * Audit disk space (ensure at least 5x database size is free on the host volume).
2. **Maintenance Phase:**
   * Execute cold snapshot (`scripts/backup.sh`).
   * Verify archive cryptographic and SQLite integrity (`scripts/verify-backup.sh`).
   * Execute upgrade (`scripts/upgrade.sh <VERSION>`).
   * Run automated post-upgrade validation (`scripts/health-check.sh`).
3. **Rollback Trigger Criteria:**
   * If `/api/health` does not respond within 30 seconds.
   * If any core provisioned dashboard fails to render.
   * If data source connectivity fails.
   * If critical alert rules fail to evaluate.
   * *Action: Immediately execute `./scripts/rollback.sh` to restore pre-upgrade state.*
