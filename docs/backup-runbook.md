# Grafana Production Backup Runbook

## 1. The Core SRE Challenge: SQLite Consistency & Backup Limitations

SQLite is an in-process, serverless relational database engine. Understanding its locking and file structure is critical before performing any backup:

```mermaid
flowchart TD
    subgraph HotCopy["Dangerous: Live/Hot File Copy"]
        GRunning["Grafana Running (Writing active sessions/alerts)"]
        DirtyPages["Uncommitted Pages in Memory Cache & WAL file"]
        LiveCP["Naive 'cp grafana.db'"]
        CorruptBackup["CORRUPT BACKUP<br>(Torn pages, missing header updates, index mismatch)"]
        GRunning --> DirtyPages
        LiveCP --> CorruptBackup
    end

    subgraph ColdCopy["Safe: SRE Graceful Cold Backup"]
        GStop["Graceful Shutdown: 'docker compose stop grafana'"]
        Flush["SQLite flushes WAL/buffers to disk & releases file lock"]
        ConsistentDB[("Consistent grafana.db on Disk")]
        SafeCP["Copy grafana.db to External Backup Directory"]
        GStart["Restart: 'docker compose start grafana'"]
        GStop --> Flush --> ConsistentDB --> SafeCP --> GStart
    end
```

### Why a Live Copy Can Fail

1. **Torn Pages:** SQLite writes to disk in 4 KB page increments. If a live copy reads `grafana.db` while Grafana is writing a transaction, the backup file can capture the first half of a write from before the commit and the second half after the commit.
2. **Write-Ahead Logging (WAL):** When Grafana writes, changes are often held in `grafana.db-wal` alongside an index in `grafana.db-shm`. A naive copy of just `grafana.db` leaves out recent transactions entirely.
3. **The SRE Cold Backup Guarantee:**
   By stopping the Grafana process gracefully with `docker compose stop grafana`, SQLite flushes all WAL pages into the main `grafana.db` file, safely closes all OS file descriptors, and guarantees **100% byte-level ACID consistency**. The container is then immediately restarted, keeping maintenance downtime to under 5 seconds.

## 2. Standard Operating Procedure (SOP)

### Execution

Execute the backup script from the project root:

```bash
cd grafana-lab-docker
./scripts/backup.sh
```

### Expected Output

```txt
======================================================================
 Starting Safe Production Backup for Grafana
 Timestamp: 20261124_141201
 Project Root: grafana-lab-docker
 Backup Destination: .../grafana_backup_20261124_141201.tar.gz
======================================================================
[+] Step 1: Checking Grafana status and recording pre-backup metadata...
[+] Step 2: Gracefully stopping Grafana container for consistent SQLite snapshot...
[+] Step 3: Copying database and persistent files...
[+] Step 4: Restarting Grafana service...
[+] Step 5: Awaiting Grafana service recovery...
    Grafana recovered successfully and is HEALTHY.
[+] Step 6: Backing up configuration and provisioning files...
[+] Step 7: Packaging backup archive...
======================================================================
 BACKUP COMPLETED SUCCESSFULLY
 Archive: .../grafana_backup_20261124_141201.tar.gz
 Archive Size: 20993765 bytes
 Database SHA256: d1ac93ca2142d1874cff30838b3697121d0ad44afff005b8d1a9cb89f9d53609
 Metadata: Embedded in archive (metadata.json)
 Checksum File: .../grafana_backup_20261124_141201.tar.gz.sha256
======================================================================
```

### Safety Principles Enforced

* **Zero Data Loss:** Existing Grafana persistent volumes are never truncated or modified.
* **Storage Location:** Backups are written outside the container to `./backups/` and excluded from Git via `.gitignore`.
* **Tamper Evidence:** Every archive is hashed with SHA256 immediately upon creation.
