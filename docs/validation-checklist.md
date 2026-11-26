# Production SRE Final Validation Checklist

| Item | Validation Check | Target / Metric | Result | Status |
| :---: | :--- | :--- | :--- | :---: |
| **1** | **Container Health** | All 4 containers running with health status | `healthy` for cadvisor, grafana, prometheus | **PASSED** |
| **2** | **Internal Network Isolation** | Node Exporter (9100) and cAdvisor (8080) unexposed | `expose:` only on `monitoring_net` | **PASSED** |
| **3** | **Prometheus Targets** | Scrapes `cadvisor`, `grafana`, `node_exporter`, `prometheus` | All 4 active targets reporting `up == 1` | **PASSED** |
| **4** | **Grafana 12 Build** | Verified version via `/api/health` | `12.4.15` (OSS, commit `22e86c4fcf`) | **PASSED** |
| **5** | **Datasource Provisioning** | Declarative Prometheus datasource (`PBFA97CFB590B2093`) | Status: `OK` (`/api/datasources/uid/.../health`) | **PASSED** |
| **6** | **Dashboard 1: Linux System** | CPU, RAM, Disk, Disk I/O, Network, Uptime | Loaded via provisioning, live data rendering | **PASSED** |
| **7** | **Dashboard 2: Docker Containers** | Active count, container availability, CPU, RAM, Net | Loaded via provisioning, 7 containers discovered | **PASSED** |
| **8** | **Dashboard 3: Grafana App** | Process memory, HTTP rate, Latency p95/p99, errors | Loaded via provisioning, live metrics rendering | **PASSED** |
| **9** | **Alert Rule Evaluation** | High CPU, High RAM, Target Unavailable | Evaluated every 30s, State: `inactive`, Health: `ok` | **PASSED** |
| **10** | **Contact Point & Policies** | Local webhook receiver (`Local-Webhook-Alerts`) | Verified via `/api/v1/provisioning/policies` | **PASSED** |
| **11** | **RBAC (Admin vs Viewer)** | User `viewer` created and restricted | Read-only confirmed (`canEdit: false`, `canSave: false`) | **PASSED** |
| **12** | **Persistent Volume Test** | Destroyed Grafana container with `docker compose rm -f -s` | User `viewer`, state, and DB survived intact | **PASSED** |
