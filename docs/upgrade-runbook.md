# Grafana 12 to Grafana 13 Upgrade Runbook

## 1. Upgrade Architecture & Safety Boundaries

Upgrading Grafana across major versions in an SRE environment requires strict adherence to three safety rules:

1. **Never use `docker compose down -v`:** Deleting persistent volumes destroys historical dashboards, preferences, and users.
2. **Never use the `:latest` tag:** Upgrades must always target an explicit, immutable semantic version (`13.3.1`).
3. **Never upgrade without a verified backup:** SQLite migrations are forward-only.

```mermaid
sequenceDiagram
    autonumber
    actor SRE as SRE Operator
    participant Script as scripts/upgrade.sh
    participant Backup as scripts/verify-backup.sh
    participant Compose as Docker Compose
    participant G13 as Grafana 13 Container
    participant DB as Persistent SQLite (grafana.db)

    SRE->>Script: Execute ./scripts/upgrade.sh 13.3.1
    Script->>Script: Validate semver format & pinned image
    Script->>Backup: Run automated verification on latest backup
    Backup-->>Script: Verified 100% Valid & Consistent
    Script->>SRE: Prompt Manual Approval Gate
    SRE->>Script: Confirm Authorization
    Script->>Compose: Update docker-compose.yml to grafana/grafana:13.3.1
    Script->>Compose: docker compose up -d --no-deps grafana
    Compose->>G13: Recreate container (Preserving Volume)
    G13->>DB: Acquire SQLite lock & check migration_log
    G13->>DB: Apply Unified Storage & Schema Migrations
    G13->>G13: Start HTTP Server & Healthcheck
    Script->>G13: Poll http://localhost:3000/api/health
    G13-->>Script: 200 OK (version 13.3.1, database ok)
    Script->>SRE: Report Upgrade Success & Archive Migration Logs
```

## 2. What Happens During SQLite Migration

When Grafana 13 initializes against a Grafana 12 `grafana.db` file:

1. **Migration Lock:** Grafana acquires an exclusive write lock on `grafana.db`.
2. **Schema Introspection:** The `migrator` package reads the `migration_log` table to determine the last migration ID applied in version 12.
3. **Sequential Execution:** It iterates through new migration steps registered in Grafana 13 (e.g. unified dashboard storage schemas, index additions, and column type enhancements):

   ```txt
   logger=settings msg="Unified migration configs enforced" storage_type=unified target=[all]
   logger=migrator msg="Starting DB migrations"
   logger=migrator msg="Executing migration" id="Add index api_key.org_id_service_account_id"
   logger=migrator msg="Executing migration" id="Increase precision of team.updated to DATETIME(3)"
   logger=migrator msg="Executing migration" id="Increase tag value column to length 512"
   logger=migrator msg="Executing migration" id="add index short_url.org_id-id"
   ```

4. **Lock Release:** After updating `migration_log`, the transaction commits, and the HTTP service binds to port 3000.

## 3. Step-by-Step Production Procedure

### Execute Upgrade

```bash
cd grafana-lab-docker
./scripts/upgrade.sh 13.3.1
```

### Safety Features

* **Pre-flight Check:** Automatically calls `./scripts/verify-backup.sh` before modifying any files.
* **Volume Preservation:** Only the `grafana` service container is recreated; the underlying volume `grafana_lab_grafana_data` is preserved intact.
* **Migration Audit Trail:** Full container migration logs are captured and timestamped in `backups/migration_<VERSION>_<TIMESTAMP>.log`.
