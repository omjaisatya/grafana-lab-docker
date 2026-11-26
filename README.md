# Production Monitoring Lab: Grafana, Prometheus & SRE Operations

A production-grade, local Linux monitoring environment powered by Docker Compose, featuring Prometheus metrics collection, Grafana visualization, automated cold backups, zero-data-loss upgrades, and disaster recovery rollback capabilities.

## Complete Beginner & SRE Master Guide

**Read the complete master guide: [docs/UPGRADE-MASTER-GUIDE.md](docs/UPGRADE-MASTER-GUIDE.md)**

Whether you are a beginner learning Docker/SRE, a developer revisiting this project after months, or a systems engineer preparing for an upgrade, the master guide explains all concepts in plain English, architecture diagrams, beginner traps to avoid, and step-by-step procedures.

## Quick Start

### 1. Start the Environment

```bash
docker compose up -d
docker compose ps
```

### 2. Access Web Interfaces

* **Grafana:** [http://localhost:3000](http://localhost:3000)
  * Default Admin: `admin` / `SreLabSecure2026!` (configured in `.env`)
  * Viewer User: `viewer` / `ViewerSecure2026!`
* **Prometheus:** [http://localhost:9090](http://localhost:9090)

## Operations Cheatsheet

| Task | Command | Purpose |
| :--- | :--- | :--- |
| **Take Backup** | `./scripts/backup.sh` | Safely takes cold SQLite database snapshot with zero data loss. |
| **Verify Backup** | `./scripts/verify-backup.sh` | Audits SHA256 checksum and tests SQLite B-tree integrity. |
| **Sandbox Test** | `./scripts/restore.sh --test` | Restores backup into isolated container on port 3005 (zero prod impact). |
| **Upgrade to v13** | `./scripts/upgrade.sh 13.3.1` | Upgrades Grafana, executes schema migrations, verifies health. |
| **Validate Health** | `./scripts/health-check.sh` | Tests API, dashboards, users, data sources, and alert rules. |
| **Safe Rollback** | `./scripts/rollback.sh` | Reverts image and restores v12 database (RTO: ~7s). |

## Repository Structure

```txt
├── docker-compose.yml              # Service definitions (Grafana, Prometheus, Node Exporter, cAdvisor)
├── .env                            # Environment configuration (ports, credentials, image tags)
├── backups/                        # Timestamped backup archives and rollback reports
├── grafana/provisioning/           # Dashboards, data sources, and alert rules as code
├── prometheus/                     # Prometheus scraping configurations and alerts
├── scripts/                        # Automated SRE maintenance scripts
└── docs/                           # Official SRE runbooks and comprehensive guides
    └── UPGRADE-MASTER-GUIDE.md     # Master beginner-friendly guide & reference manual
```
