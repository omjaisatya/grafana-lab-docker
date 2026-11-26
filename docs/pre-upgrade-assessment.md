# Grafana 12 to Grafana 13: Pre-Upgrade Assessment & Inventory Report

**Date:** 2026-11-24  
**Author:** Senior Site Reliability Engineer (Observability & Database Migration)  
**Target Environment:** Local Monitoring Stack (`grafana-lab`)  
**Assessment Status:** COMPLETED (Read-Only Inspection, Zero Changes Applied)  

## 1. System & Container Runtime Inventory

| Attribute | Detected Value | SRE Note |
| :--- | :--- | :--- |
| **Host Operating System** | Ubuntu 24.04.5 LTS (noble) | cgroups v2 kernel 6.8+ |
| **Available Disk Space** | 38 GB free on `/` (33% available) | Exceeds minimum requirements (>5 GB recommended) |
| **Docker Engine Version** | 29.9.1 | containerd-snapshotter backend |
| **Docker Compose Version** | v5.1.3 | Plugin integration |
| **Current Grafana Image** | `grafana/grafana:12.4.15` | Pinned OSS release |
| **Current Grafana Commit** | `22e86c4fcf90a9b60387f515365ab898fbd31d31` | Patch level 15 |
| **Current Database Engine** | SQLite 3 | Embedded engine |
| **Database File Location** | `/var/lib/grafana/grafana.db` | Inside named volume |
| **Database File Size** | 1,552,384 bytes (~1.5 MB) | Single file, no WAL lock held |
| **Named Persistent Volume** | `grafana_lab_grafana_data` | Mapped to `/var/lib/grafana` |
| **Prometheus Volume** | `grafana_lab_prometheus_data` | Mapped to `/prometheus` |
| **Network Isolation** | `grafana_lab_monitoring_net` | Bridge network |

## 2. Configuration & Provisioning Inventory

### 2.1 Bind Mounts

1. **Provisioning Root:** `./grafana/provisioning` $\rightarrow$ `/etc/grafana/provisioning` (Read-only `:ro`)
2. **Dashboard Provider:** `./grafana/dashboards` $\rightarrow$ `/var/lib/grafana/dashboards` (Read-only `:ro`)
3. **Persistent Volume:** `grafana_lab_grafana_data` $\rightarrow$ `/var/lib/grafana` (Read-write `:rw`)

### 2.2 Active Provisioning Definitions

- **Data Source Provisioning:** [grafana/provisioning/datasources/prometheus.yml](grafana/provisioning/datasources/prometheus.yml)
  - Data Source Name: `Prometheus` (UID: `PBFA97CFB590B2093`, Type: `prometheus`, URL: `http://prometheus:9090`)
- **Dashboard Provisioning:** [grafana/provisioning/dashboards/dashboards.yml](grafana/provisioning/dashboards/dashboards.yml)
  - Folder: `Monitoring` (Folder UID: `ag4v3trifx24ga`)
  - Provider Path: `/var/lib/grafana/dashboards`
- **Alerting Provisioning:** [grafana/provisioning/alerting/alerting.yml](grafana/provisioning/alerting/alerting.yml)
  - Rule Group: `Infrastructure-Alerts` (Interval: `30s`, Folder: `Monitoring`)
  - Contact Point: `Local-Webhook-Alerts` (`http://grafana:3000/api/health`)

## 3. Database State & Resource Inventory

### 3.1 Dashboards & Folders

| Resource Type | Title | UID | Folder |
| :--- | :--- | :--- | :--- |
| **Folder** | `Monitoring` | `ag4v3trifx24ga` | *(Root)* |
| **Dashboard** | `Linux System Monitoring` | `linux-monitoring` | `Monitoring` |
| **Dashboard** | `Docker Container Monitoring` | `docker-monitoring` | `Monitoring` |
| **Dashboard** | `Grafana Application Monitoring` | `grafana-monitoring` | `Monitoring` |

### 3.2 Alert Rules

| Rule UID | Rule Title | Severity | Condition Threshold |
| :--- | :--- | :--- | :--- |
| `high-cpu-alert` | High Host CPU Usage Alert | `warning` | Host CPU > 85% for 1m |
| `high-memory-alert` | High Host Memory Usage Alert | `critical` | Host Memory > 90% for 1m |
| `target-unavailable-alert` | Prometheus Target Unavailable Alert | `critical` | Any target `up == 0` for 30s |

### 3.3 Users & Roles

| User ID | Username | Display Name | Organization Role | Is Server Admin |
| :---: | :--- | :--- | :---: | :---: |
| 1 | `admin` | *(Default Admin)* | `Admin` | Yes |
| 2 | `viewer` | `Lab Viewer` | `Viewer` | No |

### 3.4 Plugins Installed

Pre-installed core application plugins discovered in `/var/lib/grafana/plugins`:

- `grafana-exploretraces-app`
- `grafana-lokiexplore-app`
- `grafana-metricsdrilldown-app`
- `grafana-pyroscope-app`

*No third-party or legacy community plugins installed. Zero AngularJS plugin dependencies detected.*

## 4. Grafana 13 Architectural Evolution & Breaking Changes

### 4.1 Unified Dashboard Storage Migration

Grafana 13 continues the structural evolution of metadata storage:

- **Legacy Model:** Dashboards were stored as raw JSON blobs in the `dashboard` and `dashboard_version` SQLite tables.
- **Unified Storage Architecture:** Dashboards, public links, and nested resources are mapped to the unified resource storage engine backed by Grafana's embedded API server framework.
- **Migration Consequence:** On initial startup of Grafana 13, database schema migrations run sequentially. Once the SQLite database schema is migrated forward to Grafana 13, **it cannot be read by Grafana 12**.
- **SRE Golden Rule:** If an upgrade must be rolled back, **simply downgrading the Docker image will fail or cause data corruption**. The pre-upgrade database backup must be restored prior to starting Grafana 12.

### 4.2 Target Version Selection

- Available Pinned 13.x Release: **`grafana/grafana:13.3.1`** (or `13.0.13`, `13.1.10`, `13.2.6`).
- Recommendation: Target a mature, stable patch release (e.g. `13.3.1`) to ensure all migration bugs identified in early 13.0 releases are resolved.

## 5. Pre-Upgrade Risk Assessment

| Risk Item | Risk Level | Mitigation Strategy |
| :--- | :---: | :--- |
| **SQLite Schema Irreversibility** | **HIGH** | Cold binary backup of `grafana.db` with container stopped before upgrade. |
| **Dashboard Schema Deprecation** | LOW | All 3 dashboards use modern `timeseries`, `stat`, and `gauge` panels (no legacy Graph/Table panels). |
| **Alert Interval Mismatch** | LOW | Rule group interval is already calibrated to `30s` (multiple of Grafana 10s base scheduler). |
| **Plugin Incompatibility** | NONE | Only standard pre-installed core plugins are present; no legacy Angular plugins. |
| **Disk Space Exhaustion** | NONE | 38 GB available on host disk against a 1.5 MB database. |
