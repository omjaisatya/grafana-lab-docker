# The Complete Guide to Grafana & Production Upgrades

## Monitoring Stack Architecture, SQLite Migrations, Upgrades & Disaster Recovery

## Table of Contents

1. [Core Concepts & Fundamentals](#1-core-concepts--fundamentals)
2. [Architecture & How the Pieces Fit Together](#2-architecture--how-the-pieces-fit-together)
3. [Project Directory & File Structure](#3-project-directory--file-structure)
4. [Quick Reference Cheatsheet (Everyday Commands)](#4-quick-reference-cheatsheet-everyday-commands)
5. [Step-by-Step Operator Manual](#5-step-by-step-operator-manual)
   - [Phase A: Accessing & Exploring the Monitoring Stack](#phase-a-accessing--exploring-the-monitoring-stack)
   - [Phase B: Taking a Zero-Data-Loss Cold Backup](#phase-b-taking-a-zero-data-loss-cold-backup)
   - [Phase C: Verifying the Backup & Testing Restore (Sandbox)](#phase-c-verifying-the-backup--testing-restore-sandbox)
   - [Phase D: Performing the Grafana 12 to 13 Upgrade](#phase-d-performing-the-grafana-12-to-13-upgrade)
   - [Phase E: Validating the Upgraded System](#phase-e-validating-the-upgraded-system)
   - [Phase F: Emergency Disaster Recovery Rollback](#phase-f-emergency-disaster-recovery-rollback)
6. [The 5 Critical Beginner Traps (And Why They Happen)](#6-the-5-critical-beginner-traps-and-why-they-happen)
7. [Glossary & Learning FAQ](#7-glossary--learning-faq)

## 1. Core Concepts & Fundamentals

Before touching any commands, let's understand each component of our system:

### What are the components?

- **Grafana (Visualization & UI):** A web application that connects to data sources (like Prometheus) and displays real-time graphs, dashboards, and triggers alerts.

- **Prometheus (Time-Series Database):** A database specialized in storing numbers that change over time (e.g., CPU usage every 5 seconds). It acts like a "metrics collector" that polls servers periodically.
- **Node Exporter (Host Metrics Agent):** A lightweight agent running on the Linux host that reads hardware metrics (CPU, RAM, Disk I/O, Network) and exposes them as plain text at `http://localhost:9100/metrics`.
- **cAdvisor (Container Metrics Agent):** A daemon developed by Google that inspects running Docker containers, measuring their CPU, memory, and filesystem consumption.
- **SQLite (`grafana.db`):** The internal database inside Grafana. It stores your user accounts, passwords (hashed), dashboard layouts, folders, alert rules, and settings.
- **Docker Persistent Volumes:** Directories managed by Docker on the host machine (`/var/lib/docker/volumes/...`). When a container is stopped, updated, or replaced, the data inside the persistent volume is **not lost**.

### What is an "Upgrade" in Docker?

In traditional software on a physical server, upgrading software often overwrites files in `/usr/bin/`.
In Docker, containers are **stateless and disposable**. When you upgrade Grafana:

1. Docker stops the old container running Grafana 12.
2. Docker starts a new container running Grafana 13.
3. The new container attaches to the **existing** Docker persistent volume (`grafana_data`).
4. Grafana 13 looks at the existing SQLite database (`grafana.db`) and **migrates** its internal tables to the new format.

## 2. Architecture & How the Pieces Fit Together

### System Data Flow

```mermaid
flowchart LR
    subgraph Host["Linux Host (Host & Container Metrics)"]
        NE["Node Exporter<br/>(:9100)"]
        CAD["cAdvisor<br/>(:8080)"]
    end

    subgraph Monitoring["Docker Network: monitoring_nw"]
        PROM["Prometheus TSDB<br/>(:9090)"]
        GRAF["Grafana Web UI<br/>(:3000)"]
    end

    subgraph Storage["Persistent Host Volumes"]
        VOL_PROM[("prometheus_data<br/>TSDB Historical Metrics")]
        VOL_GRAF[("grafana_data<br/>SQLite: grafana.db")]
    end

    NE -->|"Scrapes host metrics every 5s"| PROM
    CAD -->|"Scrapes container metrics every 5s"| PROM
    PROM -->|"Stores metrics"| VOL_PROM
    GRAF -->|"Queries metrics via PromQL"| PROM
    GRAF -->|"Reads/writes dashboards & users"| VOL_GRAF
    User["User / SRE Browser"] -->|"http://localhost:3000"| GRAF
```

### Upgrade & Disaster Recovery Lifecycle

```mermaid
flowchart TD
    Start["Current State: Grafana 12.4.15<br/>(Healthy on Port 3000)"] --> Backup["1. Cold Backup<br/>./scripts/backup.sh"]
    Backup --> Verify["2. Verify Archive & SQLite B-Tree<br/>./scripts/verify-backup.sh"]
    Verify --> Sandbox["3. Sandbox Restore Test<br/>./scripts/restore.sh --test (Port 3005)"]
    Sandbox --> Upgrade["4. Live Upgrade<br/>./scripts/upgrade.sh 13.3.1"]
    Upgrade --> Migrate["Grafana 13 Migrator runs<br/>Unified Dashboard Storage Applied"]
    Migrate --> Validate["5. Post-Upgrade Health Check<br/>./scripts/health-check.sh"]
    Validate --> Condition{"All Checks Passed?"}
    Condition -->|"YES"| ProductionOK["Upgrade Successful!<br/>Stack running Grafana 13.3.1"]
    Condition -->|"NO / Issues"| Rollback["6. Emergency Disaster Recovery<br/>./scripts/rollback.sh"]
    Rollback --> RestoredV12["Safe State Restored:<br/>Pre-upgrade v12 DB restored<br/>Grafana 12.4.15 active"]
```

## 3. Project Directory & File Structure

Here is the directory tree and what every file does:

```txt
grafana-lab-docker/
├── docker-compose.yml              # Defines all 4 services, volumes, networks, and healthchecks
├── .env                            # Environment variables (ports, versions, passwords)
├── backups/                        # Directory where cold backups and reports are stored
│   ├── grafana_backup_*.tar.gz     # Timestamped backup archives
│   └── rollback_report_*.txt       # Audit logs of rollback tests
├── grafana/
│   ├── Dockerfile                  # Custom Grafana Dockerfile (if custom plugins needed)
│   └── provisioning/               # "Infrastructure as Code" for Grafana
│       ├── alerting/alerting.yml   # Pre-configured alert rules and contact points
│       ├── datasources/datasources.yml # Automatic Prometheus data source configuration
│       └── dashboards/
│           ├── linux-monitoring.json   # Host CPU/RAM/Disk dashboard
│           ├── docker-monitoring.json  # Container CPU/RAM/Network dashboard
│           └── grafana-monitoring.json # Grafana internal health dashboard
├── prometheus/
│   ├── prometheus.yml              # Prometheus scrape configuration (scrape targets & intervals)
├── scripts/                        # Automation scripts for SRE operations
│   ├── backup.sh                   # Creates consistent cold backup of database & config
│   ├── verify-backup.sh            # Verifies checksums and SQLite B-tree integrity
│   ├── restore.sh                  # Restores into isolated sandbox or production
│   ├── upgrade.sh                  # Executes pinned Grafana version upgrade
│   ├── health-check.sh             # Comprehensive post-upgrade validation test suite
│   └── rollback.sh                 # Disaster recovery rollback engine
└── docs/                           # Official SRE runbooks and guides
    └── UPGRADE-MASTER-GUIDE.md     # This comprehensive master manual
```

## 4. Quick Reference Cheatsheet (Everyday Commands)

Bookmark these commands for quick reference:

| Goal | Command | What It Does |
| :--- | :--- | :--- |
| **Check Stack Status** | `docker compose ps` | Shows container status, ports, and health status. |
| **View Grafana Logs** | `docker compose logs -f grafana` | Streams live container logs to the terminal. |
| **Check Grafana Health** | `curl -s http://localhost:3000/api/health \| jq` | Returns JSON status (`{"database": "ok"}`). |
| **Create Cold Backup** | `./scripts/backup.sh` | Safely pauses Grafana, archives database, restarts service. |
| **Verify Backup** | `./scripts/verify-backup.sh` | Checks SHA256 checksum and tests SQLite database integrity. |
| **Test Sandbox Restore** | `./scripts/restore.sh --test` | Spawns a temporary Grafana on port `3005` to test restore. |
| **Upgrade to Grafana 13** | `./scripts/upgrade.sh 13.3.1` | Upgrades image, runs schema migrations, checks health. |
| **Validate Health** | `./scripts/health-check.sh` | Validates users, dashboards, folders, data sources, and alerts. |
| **Emergency Rollback** | `./scripts/rollback.sh` | Restores pre-upgrade database, reverts image, boots Grafana 12. |

## 5. Step-by-Step Operator Manual

Follow these steps in order when managing or upgrading the stack.

### Phase A: Accessing & Exploring the Monitoring Stack

1. **Verify all services are up:**

   ```bash
   docker compose ps
   ```

   *Expected output:* All four containers (`cadvisor`, `grafana`, `node_exporter`, `prometheus`) show `STATUS: Up (healthy)`.

2. **Open the web applications in your browser:**
   - **Grafana:** [http://localhost:3000](http://localhost:3000)
     - Username: `admin`
     - Password: `SreLabSecure2026!` (set in `.env`)
     - Viewer user: `viewer` / `ViewerSecure2026!`
   - **Prometheus:** [http://localhost:9090](http://localhost:9090)
     - Go to **Status -> Targets** to verify `node_exporter`, `cadvisor`, and `prometheus` are `UP (1/1)`.

3. **View Pre-loaded Dashboards:**
   In Grafana, click **Dashboards** in the left sidebar and open the **Monitoring** folder:
   - **Linux Host Monitoring:** Real-time host CPU, memory, disk, network graphs.
   - **Docker Container Monitoring:** Per-container CPU cores, memory limits, and network I/O.
   - **Grafana Monitoring:** Active user sessions, SQLite query execution times, alert evaluations.

### Phase B: Taking a Zero-Data-Loss Cold Backup

> [!IMPORTANT]
> **Why we stop Grafana for ~2 seconds during backup:**
> SQLite uses Write-Ahead Logging (`grafana.db-wal`). If you copy `grafana.db` while Grafana is running, you might copy incomplete database pages. `backup.sh` gracefully pauses Grafana, guaranteeing all data is written to disk, copies the files, and immediately starts Grafana again.

Run the backup command:

```bash
./scripts/backup.sh
```

**What you will see:**

```txt
=====================================================
  Production Grafana Backup Engine
=====================================================
[*] Checking Grafana container state... Running.
[*] Stopping Grafana container to ensure SQLite consistency...
[+] Grafana stopped safely.
[*] Creating backup staging area...
[*] Copying SQLite database and configuration from volume...
[*] Starting Grafana container back up...
[+] Grafana restarted successfully and is HEALTHY.
[*] Creating compressed timestamped archive...
[+] Backup Archive Created: backups/grafana_backup_20261124_142136.tar.gz
[+] Size: 1.2M
=====================================================
[SUCCESS] Backup completed with zero data loss.
=====================================================
```

### Phase C: Verifying the Backup & Testing Restore (Sandbox)

Never trust a backup that you haven't tested. Our tools allow you to test your backup in an isolated sandbox **without touching production**.

1. **Verify archive integrity and SQLite B-tree:**

   ```bash
   ./scripts/verify-backup.sh
   ```

   This extracts the database into a temporary directory, calculates its SHA-256 hash, and runs `PRAGMA integrity_check;` on SQLite.
   *Expected Result:* `[SUCCESS] Database integrity check returned: ok`.

2. **Test restoration into an isolated sandbox container:**

   ```bash
   ./scripts/restore.sh --test
   ```

   - What this does: Launches a separate Grafana container on port **3005** using a temporary volume, loads your backup database, queries its API, confirms all dashboards and users exist, and then destroys the temporary container.
   - *Production impact:* **Zero impact on port 3000.**

### Phase D: Performing the Grafana 12 to 13 Upgrade

When you are ready to upgrade your live Grafana instance:

1. **Run the upgrade script with the pinned target version:**

   ```bash
   ./scripts/upgrade.sh 13.3.1
   ```

2. **Confirm the prompt:**
   The script will display:

   ```txt
   [SAFETY CHECK] Are you sure you want to upgrade production Grafana to 13.3.1?
   Type YES to confirm:
   ```

   Type `YES` and press `Enter`.

3. **What happens under the hood:**
   - Checks that a backup exists in `backups/`.
   - Pulls the official image `grafana/grafana:13.3.1`.
   - Updates `docker-compose.yml` with the new image tag.
   - Recreates the Grafana container (`docker compose up -d grafana`).
   - Grafana 13 starts, detects the existing database in `grafana_data`, and runs database migrations.
   - The script waits for the `/api/health` endpoint to return `HTTP 200`.

### Phase E: Validating the Upgraded System

Immediately after upgrading, run the automated health check:

```bash
./scripts/health-check.sh
```

**The script tests 7 distinct SRE criteria:**

1. **Version check:** Confirms `13.3.1` is running.
2. **Health endpoint:** Confirms `/api/health` reports `database: ok`.
3. **Dashboards check:** Confirms Linux, Docker, and Grafana dashboards are all present.
4. **Folder check:** Confirms the `Monitoring` folder UID is intact.
5. **Users check:** Confirms `admin` and `viewer` accounts exist and can authenticate.
6. **Data Source connectivity:** Queries Prometheus on port `9090` through Grafana's proxy.
7. **Alert Rules:** Confirms `HighCpuUsage` and `HighMemoryUsage` rules are active.

If all 7 tests pass, your upgrade is complete and production-certified!

### Phase F: Emergency Disaster Recovery Rollback

If Grafana 13 fails to start, displays broken panels, or experiences unexpected issues, do **not** panic.

Execute the one-command rollback:

```bash
./scripts/rollback.sh
```

#### What `rollback.sh` does automatically in ~7 seconds

1. Locates the pre-upgrade backup archive in `backups/`.
2. Stops the Grafana 13 container.
3. Attaches a helper container to the volume `grafana_lab_grafana_data`.
4. Overwrites the migrated `grafana.db` with the pre-upgrade v12 database backup.
5. Enforces correct permissions (`UID 472:0`).
6. Reverts `docker-compose.yml` back to `image: grafana/grafana:12.4.15`.
7. Starts Grafana 12.
8. Runs health checks and prints a rollback report.

Your system is now restored to its exact pre-upgrade state with zero data corruption.

## 6. The 5 Critical Beginner Traps (And Why They Happen)

### Trap 1: The "Naive Downgrade" Trap (Image Tag Rollback without Database Restore)

- **The Mistake:** An operator upgrades to Grafana 13, notices a problem, and simply edits `docker-compose.yml` to set `image: grafana/grafana:12.4.15` and runs `docker compose up -d`.

- **Why it crashes:** When Grafana 13 boots, it applies forward-only schema migrations (e.g. Unified Dashboard Storage). Grafana 12 does not know about these new tables or columns. When Grafana 12 starts against a v13 database, it crashes with:

  ```txt
  logger=migrator level=error msg="Migration failed" error="attempt to write a readonly database"
  ```

- **The Rule:** You **must** restore the pre-upgrade SQLite database file when rolling back to an older Grafana version.

### Trap 2: Running `docker compose down -v`

- **The Mistake:** Typing `docker compose down -v` instead of `docker compose down`.

- **Why it is fatal:** The `-v` flag stands for `--volumes`. It instructs Docker to **permanently delete** all named volumes (`grafana_lab_grafana_data` and `grafana_lab_prometheus_data`). All your user accounts, dashboards, alert rules, and months of historical Prometheus data will be instantly erased.
- **The Rule:** Never use `-v` in production. Use `docker compose stop` or `docker compose down` (without `-v`).

### Trap 3: The Hot Copy Trap (Copying SQLite while Running)

- **The Mistake:** Copying `/var/lib/grafana/grafana.db` using `docker cp` while Grafana is under active write load.

- **Why it corrupts:** SQLite uses a Write-Ahead Log (`grafana.db-wal`). Active transactions reside in memory or the WAL file. Copying only the main file produces a "torn page" backup that fails SQLite integrity checks (`PRAGMA integrity_check`).
- **The Rule:** Always stop the container for ~2 seconds using `./scripts/backup.sh` before archiving the SQLite database.

### Trap 4: File Ownership Mismatch (`UID 472:0` vs `root`)

- **The Mistake:** Copying a backup back into the Docker volume using standard `sudo cp` or `rsync`.

- **Why it fails:** Files copied by `sudo` belong to `root:root` (UID 0). Inside the Grafana container, the process runs as an unprivileged user named `grafana` with UID `472`. If `grafana.db` is owned by `root`, Grafana cannot open or write to its own database.
- **The Rule:** Whenever restoring files into the volume, always run `chown -R 472:0 /var/lib/grafana`. All our scripts do this automatically.

### Trap 5: Alert Interval Divisibility by 10s

- **The Mistake:** Setting `interval: 15s` in `grafana/provisioning/alerting/alerting.yml`.

- **Why it crashes:** Grafana 12+ unified alerting engine has a base scheduler tick of 10 seconds. All alert rule group intervals must divide cleanly by 10 (e.g., `10s`, `20s`, `30s`, `60s`). Setting `15s` causes Grafana to abort during startup with a fatal provisioning error.
- **The Rule:** Always use multiples of 10s for alerting intervals.

## 7. Glossary & Learning FAQ

### What is a Time-Series Database (TSDB)?

A database optimized for storing sequences of values measured over time (timestamp + metric name + labels + value). Prometheus is a TSDB; it does not store relational tables like MySQL, but streams of numbers.

### What is PromQL?

Prometheus Query Language. It allows you to write math queries against your servers. For example:

```promql
100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)
```

*In plain English:* Calculate the percentage of CPU time that is **not** idle over the last 1 minute across each server.

### What is WAL (Write-Ahead Logging)?

In SQLite, instead of writing changes directly to the main database file immediately, changes are written sequentially to a separate file ending in `-wal`. Periodically, SQLite performs a "checkpoint" where it merges the WAL file back into the main database file.

### Why do we pin Docker images (e.g., `grafana:12.4.15` instead of `grafana:latest`)?

If you use `:latest`, every time a container restarts or is pulled on a new machine, Docker might download a brand new major version with unexpected breaking changes. Pinning exact semantic versions (`MAJOR.MINOR.PATCH`) ensures your production environment is deterministic, predictable, and reproducible.

## 8. Summary of All Scripts

| Script | How to Run | Purpose |
| :--- | :--- | :--- |
| **Backup** | `./scripts/backup.sh` | Safely snapshots the database, configs, and plugins into `backups/`. |
| **Verify Backup** | `./scripts/verify-backup.sh` | Verifies SHA256 checksum and tests SQLite database integrity. |
| **Sandbox Restore** | `./scripts/restore.sh --test` | Tests restoring the backup in an isolated container on port 3005. |
| **Production Upgrade** | `./scripts/upgrade.sh 13.3.1` | Upgrades Grafana to 13.3.1, runs migrations, verifies health. |
| **Health Check** | `./scripts/health-check.sh` | Validates API, dashboards, users, data sources, and alert rules. |
| **Rollback** | `./scripts/rollback.sh` | Reverts the image and database back to Grafana 12 safely. |

*For any questions or troubleshooting scenarios, refer to [docs/troubleshooting.md](docs/troubleshooting.md).*
