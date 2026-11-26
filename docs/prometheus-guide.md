# Prometheus Configuration & Architecture Guide

## 1. Prometheus Architecture Overview

Prometheus is a pull-based monitoring system and time-series database (TSDB).

```mermaid
flowchart LR
    subgraph Targets["Monitored Targets"]
        NE["Node Exporter (:9100)"]
        CA["cAdvisor (:8080)"]
        GR["Grafana (:3000)"]
        PR["Prometheus (:9090)"]
    end

    subgraph Prometheus["Prometheus Server"]
        Scraper["Retrieval Engine (Pull)"]
        TSDB["Time Series Database (Local Storage)"]
        PromQL["PromQL Engine (Query API)"]
        Rules["Rule Evaluator"]
    end

    NE -->|Pull /metrics| Scraper
    CA -->|Pull /metrics| Scraper
    GR -->|Pull /metrics| Scraper
    PR -->|Pull /metrics| Scraper

    Scraper -->|Append Samples| TSDB
    Rules -->|Alert/Record| TSDB
    PromQL -->|Read Data| TSDB
```

## 2. Configuration Breakdown (`prometheus.yml`)

Here is our active configuration file:

```yaml
global:
  scrape_interval: 15s     # How frequently Prometheus scrapes targets
  evaluation_interval: 15s # How frequently alert and recording rules are evaluated
  scrape_timeout: 10s      # Maximum wait time before marking a scrape as failed

scrape_configs:
  - job_name: "prometheus"
    static_configs:
      - targets: ["localhost:9090"]

  - job_name: "node_exporter"
    static_configs:
      - targets: ["node_exporter:9100"]

  - job_name: "cadvisor"
    static_configs:
      - targets: ["cadvisor:8080"]

  - job_name: "grafana"
    static_configs:
      - targets: ["grafana:3000"]
```

### Key Concepts

1. **`scrape_interval` vs `evaluation_interval`:**
   - `scrape_interval`: The frequency at which Prometheus pulls metrics from each endpoint. 15 seconds is a standard balance between real-time granularity and storage efficiency.
   - `evaluation_interval`: How often Prometheus evaluates alerting rules (e.g. "Is CPU > 85%?").
2. **`targets` & DNS Resolution:**
   - Because containers are attached to the `grafana_lab_monitoring_net` bridge network, Prometheus uses Docker's embedded DNS server (`127.0.0.11`) to resolve `node_exporter`, `cadvisor`, and `grafana` directly to their container IP addresses.
3. **Exporters:**
   - An exporter is an adapter that translates non-Prometheus metrics into Prometheus text format (`text/plain; version=0.0.4`).
   - `Node Exporter` translates `/proc` and `/sys` data.
   - `cAdvisor` translates Docker cgroups data.
   - `Grafana` natively exposes metrics on `/metrics`.

## 3. PromQL Core Concepts & Data Types

Every time series in Prometheus is identified by a metric name and key-value label pairs:
`metric_name{label1="value1", label2="value2"}`

### The Four Metric Types

1. **Counter:** A cumulative counter that only increases or resets to zero on restart.
   - *Example:* `http_requests_total`, `node_cpu_seconds_total`.
   - *Function:* Always use `rate()` or `increase()` on counters:
     `rate(node_cpu_seconds_total[5m])`
2. **Gauge:** A numerical value that can go up and down (instantaneous snapshot).
   - *Example:* `node_memory_MemFree_bytes`, `container_memory_usage_bytes`.
3. **Histogram:** Samples observations (usually request durations or response sizes) and counts them in configurable buckets (`le` label), while also counting total events and sum.
   - *Example:* `grafana_http_request_duration_seconds_bucket`.
4. **Summary:** Similar to histograms, but calculates configurable quantiles over a sliding time window.

## 4. Fundamental PromQL Queries for Verification

| Goal | PromQL Query | Explanation |
| :--- | :--- | :--- |
| Target Health | `up` | Returns `1` for reachable targets, `0` for failed targets. |
| Host CPU Idle % | `rate(node_cpu_seconds_total{mode="idle"}[5m]) * 100` | Calculates rate of CPU idle time per core. |
| Host Free Memory (GB) | `node_memory_MemAvailable_bytes / 1024 / 1024 / 1024` | Converts available memory bytes into Gigabytes. |
| Container Memory | `container_memory_usage_bytes{name!=""}` | Memory consumption across active containers. |
| Grafana Version | `grafana_build_info` | Metadata about the running Grafana build. |
