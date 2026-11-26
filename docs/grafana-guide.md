# Grafana 12 Configuration & SQLite Internals Guide

## 1. Accessing Grafana 12

- **URL:** [http://localhost:3000](http://localhost:3000)
- **Default Port:** `3000` (Configured via `GRAFANA_PORT` in `.env`)
- **Admin Username:** `admin` (Configured via `GF_SECURITY_ADMIN_USER` in `.env`)
- **Admin Password:** Configured via `GF_SECURITY_ADMIN_PASSWORD` in `.env` (Never stored in source code)

## 2. Declarative Provisioning (Configuration-as-Code)

Rather than clicking buttons in the UI, production SRE practices require **Infrastructure-as-Code (IaC)**. Grafana automatically loads YAML files placed in `/etc/grafana/provisioning/`.

### 2.1 Data Source Provisioning (`grafana/provisioning/datasources/prometheus.yml`)

```yaml
apiVersion: 1

datasources:
  - name: Prometheus
    type: prometheus
    access: proxy
    url: http://prometheus:9090
    isDefault: true
    jsonData:
      httpMethod: POST
      manageAlerts: true
      prometheusType: Prometheus
      prometheusVersion: "3.2.1"
      cacheLevel: "Medium"
    editable: true
```

- **`access: proxy`**: Requests from the user's browser are proxied through Grafana backend to `http://prometheus:9090`. The browser never needs direct network access to the Prometheus container.

- **`isDefault: true`**: Any new panel created will automatically use Prometheus without manual selection.

### 2.2 Dashboard Provisioning (`grafana/provisioning/dashboards/dashboards.yml`)

```yaml
apiVersion: 1

providers:
  - name: "Default Monitoring"
    orgId: 1
    folder: "Monitoring"
    type: file
    disableDeletion: false
    updateIntervalSeconds: 10
    allowUiUpdates: true
    options:
      path: /var/lib/grafana/dashboards
      foldersFromFilesStructure: false
```

- Watches `/var/lib/grafana/dashboards` every 10 seconds.

- Whenever a JSON dashboard file is added or updated on disk, Grafana reloads it without needing a container restart.

## 3. Grafana's SQLite Database Deep Dive

Grafana stores its application metadata in an embedded **SQLite** database located at `/var/lib/grafana/grafana.db`.

```mermaid
flowchart TD
    subgraph Container["Grafana 12 Container"]
        GrafanaEngine["Grafana Go Backend"]
        SQLiteEngine["Embedded SQLite Driver"]
        DBFile["/var/lib/grafana/grafana.db"]
    end

    subgraph HostVolume["Docker Persistent Volume (grafana_lab_grafana_data)"]
        PersistDB[("grafana.db<br>Users, Orgs, Permissions, Revisions")]
    end

    GrafanaEngine --> SQLiteEngine
    SQLiteEngine --> DBFile
    DBFile <===>|Mounted| PersistDB
```

### Key Tables Inside `grafana.db`

- **`user` & `org_user`**: Holds user profiles, bcrypt-hashed passwords, and organization memberships.

- **`data_source`**: Stores provisioned and UI-created data source configurations.
- **`dashboard` & `dashboard_version`**: Stores dashboard schemas, revision numbers, and version history for rollbacks.
- **`dashboard_acl`**: Folder and dashboard permissions (Admin, Editor, Viewer).
- **`alert_rule` & `alert_instance`**: Grafana 9+ Unified Alerting rules and current firing state.
- **`migration_log`**: Records all internal schema migrations executed across Grafana version upgrades.

### Why Persistent Storage is Critical

Without a persistent Docker volume mounted to `/var/lib/grafana`, every time the container is destroyed (`docker compose down`), the SQLite database is wiped. With our named volume `grafana_lab_grafana_data`, all accounts, preferences, and state survive indefinitely.
