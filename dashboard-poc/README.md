# Pinot Dashboard POC

A local, runnable proof of concept for [docs/pinot-use-cases.md](../docs/pinot-use-cases.md) Use Case 1b: a Kafka order-event stream, ingested live into an Apache Pinot upsert table, enriched at query time with static reference data, and rendered on a live SvelteKit dashboard.

Names and fields are generic (`orders`, `customers`, `products`) — not tied to any real company — but the shape (upsert-heavy fact stream + slow-changing dimension join) mirrors the two real use cases in that doc.

## Stack (pinned to current stable OSS releases)

| Component | Version | Role |
|---|---|---|
| Apache Kafka | 4.4.0 (KRaft, no ZooKeeper) | Stream transport for order events |
| ZooKeeper | 3.9.2 | Pinot's own cluster metadata store (unrelated to Kafka, which no longer needs ZK) |
| Apache Pinot | 1.6.0 | Controller + Broker + Server |
| PostgreSQL | 19 | Static reference data (customers, products) |
| Python | 3.12+ | Streaming simulator + dimension export |
| SvelteKit | latest (via `sv create`) | Dashboard frontend, TypeScript + Tailwind |

## Architecture

```mermaid
flowchart LR
    SIM["simulator/producer.py\n(Python)"] --> KT["Kafka topic: orders"]
    KT --> RT["Pinot REALTIME table: orders\n(partial upsert + star-tree)"]

    PG[("Postgres\ncustomers, products")] -- "simulator/export_dimensions.py" --> CSV[CSV snapshot]
    CSV -- "pinot-admin LaunchDataIngestionJob" --> DIM["Pinot Dimension Tables\ncustomers, products"]

    RT -- "JOIN (multi-stage engine)" --> API["SvelteKit /api/stats\n(server-side)"]
    DIM -- "JOIN (multi-stage engine)" --> API
    API --> UI["SvelteKit dashboard\n(polls every 2s)"]
```

## Prerequisites

- Docker Desktop (with Compose v2+)
- Python 3.11+
- Node.js 20+ and npm

## Quick start

```powershell
# 1. Bring up Kafka, Pinot, Postgres; create topics/tables; load dimension snapshots
.\scripts\bootstrap.ps1          # or: bash scripts/bootstrap.sh on macOS/Linux

# 2. Start the stream simulator (separate terminal, keep it running)
simulator\.venv\Scripts\python.exe simulator\producer.py

# 3. Start the dashboard (separate terminal)
cd frontend
npm run dev
# open http://localhost:5173
```

Pinot's own query console is at `http://localhost:9000/#/query` if you want to run ad-hoc SQL directly.

For the HA version of this stack on Kubernetes (`kind`) instead of plain Docker Compose, see `k8s/` — `k8s/deploy.sh` targets whatever cluster is already current in your kubeconfig, and `kind create cluster` can be backed by either Docker (default) or Podman (`bash k8s/create-cluster-podman.sh`).

## What to look at

- **Orders by status** — a live `GROUP BY` straight off the upsert table. Every order_id has exactly one current row; the simulator overwrites it in place as status advances.
- **Revenue by region × category** — the stream/static join: order quantities (streaming) multiplied by product prices and grouped by customer region (both from Postgres-sourced Dimension Tables), computed live via Pinot's multi-stage query engine.
- **Recent order activity** — ordered by `event_ts DESC`; demonstrates that querying the table returns current state per key, not the full event history.

## Test scenarios

1. **Cold start** — run bootstrap, confirm `orders`, `customers`, `products` all show 0 or seeded rows at `http://localhost:9000/#/query`, then start the simulator and watch counts climb within a couple of seconds.
2. **Upsert correctness** — pick an `order_id` from the dashboard's recent-activity table, query it directly in the Pinot console (`SELECT * FROM orders WHERE order_id = '...'`) across a few seconds while the simulator runs; confirm exactly one row is ever returned and its `status` advances rather than duplicating.
3. **Join correctness** — spot-check one row of "revenue by region × category" against a manual calculation from the Postgres tables (`SELECT * FROM customers WHERE region = '...'`, `SELECT * FROM products WHERE category = '...'`) and the simulator's emitted quantities.
4. **Restart resilience** — `docker compose restart pinot-server`, confirm the dashboard keeps updating (ingestion resumes from Kafka) without re-running bootstrap.

## Project layout

```
dashboard-poc/
  docker-compose.yml       # Kafka, ZooKeeper (Pinot-only), Pinot controller/broker/server, Postgres
  postgres/init/           # schema + seed for customers/products (auto-run on first container start)
  pinot/
    schemas/               # Pinot schema JSON (orders, customers, products)
    tables/                # Pinot table config JSON (REALTIME upsert; 2x OFFLINE dimension tables)
    jobspecs/               # batch ingestion job specs that load CSV snapshots into dimension tables
    data-exchange/          # generated CSVs land here (gitignored) -- shared volume with pinot-controller
  simulator/
    producer.py             # streams order events to Kafka
    export_dimensions.py    # snapshots Postgres -> CSV for the dimension-table load
  frontend/                 # SvelteKit dashboard
  scripts/bootstrap.ps1|sh  # one-shot environment setup
```

## Cleaning up

```
docker compose down -v
```
