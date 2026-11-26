# Grafana Restoration & Backup Verification Runbook

## 1. Restoration Architecture & Safety Isolation

In production SRE operations, **an unverified backup is not a backup**. However, testing a restore directly against the production database risks service outages or accidental corruption.

We solve this using **Isolated Sandbox Testing**:

```mermaid
flowchart TD
    subgraph Archive["Verified Backup Artifact"]
        Tarball["grafana_backup_<TIMESTAMP>.tar.gz"]
        SHA["grafana_backup_<TIMESTAMP>.tar.gz.sha256"]
    end

    subgraph Verification["Integrity Verification Engine ('verify-backup.sh')"]
        CheckSHA["Step 1: Checksum Match"]
        CheckGzip["Step 2: Gzip Archive Validity"]
        CheckFiles["Step 3: Required Asset Presence"]
        CheckBtree["Step 4: SQLite PRAGMA B-Tree & Foreign Key Check"]
    end

    subgraph RestorationSandbox["Isolated Sandbox Engine ('restore.sh --test')"]
        TempVol[("Isolated Volume:<br>grafana_restore_test_data")]
        TempCont["Isolated Container:<br>grafana_restore_test (:3005)"]
        TestAPI["API Validation:<br>Users, Passwords, RBAC, DataSources, Dashboards"]
        Cleanup["Automated Teardown & Deletion"]
    end

    subgraph Production["Production Environment (Port 3000)"]
        ProdCont["Grafana Production (:3000)<br>UNTOUCHED & RUNNING"]
        ProdVol[("Production Volume:<br>grafana_lab_grafana_data")]
    end

    Archive --> Verification
    Verification --> RestorationSandbox
    RestorationSandbox --> TempVol --> TempCont --> TestAPI --> Cleanup

    Production -.->|Completely Isolated| RestorationSandbox
```

## 2. Backup Verification Procedure (`scripts/verify-backup.sh`)

### What It Tests

1. **Cryptographic Checksum:** Re-computes SHA256 of the `.tar.gz` and asserts equality against `.sha256`.
2. **Decompression & File Table:** Tests for gzip header corruption or truncated records.
3. **Asset Completeness:** Confirms presence of `grafana.db`, `metadata.json`, `provisioning/`, `dashboards/`, and `docker-compose.yml`.
4. **SQLite Low-Level Integrity:**
   * `PRAGMA integrity_check;`: Scans all B-trees, index structures, free-lists, and page references.
   * `PRAGMA quick_check;`: Verifies page interior pointers.
   * `PRAGMA foreign_key_check;`: Confirms referential integrity across all 87 tables.

### Run Verification

```bash
./scripts/verify-backup.sh
```

## 3. Isolated Sandbox Restoration (`scripts/restore.sh --test`)

### How It Works

* Launches a separate ephemeral volume (`grafana_restore_test_data`) and container (`grafana_restore_test`) bound to port **3005**.
* Mounts the extracted backup database and provisioning configs into the test instance.
* Connects to the test instance REST API and programmatically verifies:
  * Admin login (`admin` / `SreLabSecure2026!`).
  * Restricted viewer login (`viewer` / `ViewerLabSecure2026!`) with `canSave: false`.
  * Provisioned `Prometheus` data source connection.
  * Successful loading of all 3 dashboards and 3 alert rules.
* Automatically tears down the test container and volume upon completion.
* **Production port 3000 and the live database remain online and untouched.**

### Run Sandbox Test

```bash
./scripts/restore.sh --test
```

## 4. Production Disaster Recovery Procedure (`scripts/restore.sh --production`)

If a catastrophic failure occurs during an upgrade or host malfunction:

```bash
./scripts/restore.sh --production backups/grafana_backup_<TIMESTAMP>.tar.gz
```

* Prompts for explicit typed confirmation (`RESTORE-PRODUCTION`).
* Stops the live Grafana container.
* Overwrites `/var/lib/grafana/grafana.db` with the verified backup copy.
* Restarts the Grafana container and monitors healthcheck recovery.
