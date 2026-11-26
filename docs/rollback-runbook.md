# Grafana Disaster Recovery & Safe Rollback Runbook

## 1. The Core SRE Principle: Why Naive Image Downgrades Fail

When Grafana undergoes a major version upgrade (e.g. Grafana 12 to Grafana 13), it applies schema migrations to the persistent SQLite database (`grafana.db`).

```mermaid
flowchart TD
    subgraph Naive["Dangerous: Naive Image Downgrade"]
        G13Migrated[("grafana.db<br>(Migrated with Grafana 13 schema & Unified Storage)")]
        NaiveRevert["Change docker-compose.yml image tag back to 12.4.15"]
        G12Crash["FATAL CRASH / CORRUPTION<br>Grafana 12 cannot read v13 schema constraints or unified storage"]
        G13Migrated --> NaiveRevert --> G12Crash
    end

    subgraph SafeRollback["SRE Standard: Complete State Restoral"]
        Stop["Step 1: Gracefully stop Grafana 13 container"]
        RestoreDB["Step 2: Restore pre-upgrade grafana.db snapshot into volume"]
        RevertTag["Step 3: Revert docker-compose.yml image tag to 12.4.15"]
        StartG12["Step 4: Start Grafana 12 with 100% compatible database"]
        Audit["Step 5: Automated API & RBAC Audit"]
        Stop --> RestoreDB --> RevertTag --> StartG12 --> Audit
    end
```

### The Naive Downgrade Failure

If an operator simply changes the image tag from `13.3.1` back to `12.4.15` without restoring the pre-upgrade database, Grafana 12 will attempt to boot against the newly migrated schema. Because SQLite migrations are strictly forward-only, Grafana 12 encounters unknown column types, missing legacy tables, or un-checkpointed WAL frames, resulting in:

* Immediate container crash loops.
* `Error: attempt to write a readonly database` or schema constraint violations.
* Unrecoverable corruption of user sessions and dashboard pointers.

## 2. The Safe Rollback Standard Operating Procedure

The automated rollback engine is provided in [scripts/rollback.sh](scripts/rollback.sh).

### Execution Command

```bash
cd grafana-lab-docker
./scripts/rollback.sh
```

### Script Workflow

1. **Audits Backup Archive:** Confirms the pre-upgrade backup archive passes SHA256 and SQLite B-tree checks.
2. **Stops Grafana 13:** Halts active writes and releases database locks.
3. **Restores Pre-Upgrade Database Snapshot:** Injects the verified pre-upgrade `grafana.db` file directly into the `grafana_lab_grafana_data` volume with correct ownership (`472:0`).
4. **Reverts Configuration:** Sets the image in `docker-compose.yml` to `grafana/grafana:12.4.15`.
5. **Boots Grafana 12:** Recreates the container without touching Prometheus or exporter containers.
6. **Validates State:** Asserts that `/api/health` reports `12.4.15` and verifies `admin`, `viewer`, datasources, dashboards, and alert rules.
7. **Produces Disaster Recovery Report:** Saves execution metrics to `backups/rollback_report_<TIMESTAMP>.txt`.
