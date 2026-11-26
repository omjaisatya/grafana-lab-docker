# Setup and Operations Guide

## Prerequisites

- Ubuntu 22.04+ (Detected: Ubuntu 24.04 LTS)
- Docker 24.0+
- Docker Compose v2+

## Managing the Stack

### 1. Starting the Containers

To start all services in detached mode (background):

```bash
docker compose up -d
```

### 2. Checking Service Status and Health

```bash
docker compose ps
```

Look for `(healthy)` next to `grafana` and `prometheus`.

### 3. Viewing Logs

Follow logs for all services:

```bash
docker compose logs -f
```

Or inspect a specific container's logs:

```bash
docker compose logs -f grafana
docker compose logs -f prometheus
```

### 4. Stopping the Stack

To stop the services without deleting data:

```bash
docker compose down
```

To stop the services and remove containers, networks, but KEEP persistent volumes:

```bash
docker compose down
```

*(Volumes `grafana_lab_prometheus_data` and `grafana_lab_grafana_data` persist across restarts).*

## Network & Security Architecture

- **Grafana** is exposed on `http://localhost:3000`.
- **Prometheus** is exposed on `http://localhost:9090`.
- **Node Exporter (9100)** and **cAdvisor (8080)** are only reachable on the internal `grafana_lab_monitoring_net` bridge network. They are NOT exposed to the host machine or public internet.
