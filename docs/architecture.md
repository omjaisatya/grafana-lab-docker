# Monitoring Stack Architecture

## Overview

This project sets up an observability stack using **Prometheus**, **Grafana OSS 12.x**, **Node Exporter**, and **cAdvisor**, orchestrated via **Docker Compose**.

```mermaid
flowchart TD
    subgraph Host["Ubuntu Linux Host"]
        subgraph Kernel["Host Metrics & OS Resources"]
            SysProc["/proc, /sys, Root FS"]
            DockerDaemon["Docker Engine & cgroups"]
        end

        subgraph DockerNet["Isolated Docker Network (monitoring_net)"]
            NodeExp["Node Exporter<br/>(Collects Host OS Metrics)"]
            CAdv["cAdvisor<br/>(Collects Container Metrics)"]
            Grafana["Grafana OSS 12.x<br/>(Visualization & Dashboards)"]
            Prom["Prometheus TSDB<br/>(Scrapes & Stores Metrics)"]
        end

        SysProc -.->|Mounted Read-Only| NodeExp
        DockerDaemon -.->|Mounted Read-Only| CAdv

        NodeExp -->|"Metrics Scraped :9100"| Prom
        CAdv -->|"Metrics Scraped :8080"| Prom

        Prom -.->|"PromQL Queries :9090"| Grafana
    end

    User["DevOps / SRE Engineer"] -->|"Browser HTTP :3000"| Grafana
    User -.->|"Direct Prometheus UI :9090 (Debug)"| Prom
```

## Component Responsibilities

| Component | Role | How It Gathers Data | Port (Internal) |
| :--- | :--- | :--- | :--- |
| **Node Exporter** | Host OS metrics | Reads `/proc`, `/sys`, disk mounts mounted read-only from the host. | `9100` |
| **cAdvisor** | Container metrics | Reads Docker socket, `/sys/fs/cgroup`, and `/var/run/docker.sock` to inspect containers. | `8080` |
| **Prometheus** | Time-series database & metrics scraper | Pulls (scrapes) HTTP `/metrics` endpoints from all targets periodically. | `9090` |
| **Grafana 12.x** | Visualization & Alerting UI | Executes PromQL queries against Prometheus and renders graphs/dashboards. | `3000` |
