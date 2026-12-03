# Pinot Dashboard POC

A runnable proof of concept for [docs/pinot-use-cases.md](../docs/pinot-use-cases.md) Use Case 1b: a Kafka order-event stream, ingested live into an Apache Pinot upsert table, enriched at query time with static reference data, and rendered on a live SvelteKit dashboard.

Names and fields are generic (`orders`, `customers`, `products`) — not tied to any real company — but the shape (upsert-heavy fact stream + slow-changing dimension join) mirrors the two real use cases in that doc.

**Two ways to run this**, same application code and Pinot table configs either way:

| | Single-node POC | Production-style HA |
|---|---|---|
| Orchestration | `docker-compose.yml` | Kubernetes (`kind`), manifests in `k8s/` |
| Pinot Controller | ×1 | ×3, Helix leader election |
| ZooKeeper | ×1 | ×3, real quorum |
| Pinot Server | ×1 | ×4, required anti-affinity (1 per node) |
| Pinot Broker | ×1 | ×2, behind a k8s Service (the load balancer) |
| Pinot Minion | — | ×1, runs `UpsertCompactionTask` |
| Kafka `orders` partitions | 1 | 8 |
| `orders` replication | 1 | 3 |
| Query quota | — | `maxQueriesPerSecond: 15` on `orders` |

The full visual walkthrough of all of this — segment internals, the hop-by-hop query path, partition/replica-group consumption, and the HA topology with an honest done/gap production-readiness panel — is **[docs/pinot-internals.html](../docs/pinot-internals.html)**.

## Stack (pinned to current stable OSS releases)

| Component | Version | Role |
|---|---|---|
| Apache Kafka | 4.4.0 (KRaft, no ZooKeeper) | Stream transport for order events |
| ZooKeeper | 3.9.2 | Pinot's own cluster metadata store (unrelated to Kafka, which no longer needs ZK) |
| Apache Pinot | 1.6.0 | Controller + Broker + Server + Minion |
| PostgreSQL | 19 | Static reference data (customers, products) |
| Python | 3.12+ | Streaming simulator + dimension export |
| SvelteKit | latest (via `sv create`) | Dashboard frontend, TypeScript + Tailwind |
| kind | 0.33+ | Local Kubernetes, HA path only |

## Architecture

```mermaid
flowchart LR
    SIM["simulator/producer.py\n(Python, key=order_id)"] --> KT["Kafka topic: orders"]
    KT --> RT["Pinot REALTIME table: orders\n(partial upsert)"]

    PG[("Postgres\ncustomers, products")] -- "simulator/export_dimensions.py" --> CSV[CSV snapshot]
    CSV -- "pinot-admin LaunchDataIngestionJob" --> DIM["Pinot Dimension Tables\ncustomers, products"]

    RT -- "JOIN (multi-stage engine)" --> API["SvelteKit /api/stats\n(server-side)"]
    DIM -- "JOIN (multi-stage engine)" --> API
    API --> UI["SvelteKit dashboard\n(polls every 2s)"]
```

---

## Option A — Quick start (Docker Compose, single-node POC)

### Prerequisites

- Docker Desktop (with Compose v2+)
- Python 3.11+
- Node.js 20+ and npm

### Setup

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

### Cleaning up

```
docker compose down -v
```

---

## Option B — Production-style HA (Kubernetes via `kind`)

Same application (simulator, SvelteKit dashboard, Pinot table configs) — this path stands up the full topology in the table above instead of one of everything. `kind` needs a container runtime underneath it to host its "nodes"; pick whichever you have.

### Prerequisites (either runtime)

- `kubectl`
- `kind` 0.33+
- Python 3.11+, Node.js 20+ and npm (same as Option A)

### B1 — with Docker

```bash
kind create cluster --config k8s/kind-cluster.yaml
bash k8s/deploy.sh
```

### B2 — with Podman (no Docker required)

```bash
bash k8s/create-cluster-podman.sh
```

This does the same two steps as B1 (cluster create + `deploy.sh`), just with `KIND_EXPERIMENTAL_PROVIDER=podman` set so `kind` hosts its nodes on Podman instead of Docker. It also starts the Podman machine (the Linux VM Podman runs in on Windows/Mac, same role as Docker Desktop's WSL2 backend) if it isn't already running. `k8s/deploy.sh` itself is pure `kubectl` and doesn't change between the two — nothing downstream of cluster creation cares which runtime is underneath.

**Known issue on Windows**, hit and documented while verifying this script: Podman 5.8.10 via winget can fail all container networking with `netavark ... nftables error`, an upstream Podman/WSL2 kernel compatibility gap, not specific to kind. See the comment block at the top of `k8s/create-cluster-podman.sh` for exactly what was tried and what didn't fix it.

### After either B1 or B2

```bash
# port-forward the services you need on the host
kubectl port-forward -n warehouse svc/pinot-controller 9000:9000 &
kubectl port-forward -n warehouse svc/pinot-broker 8099:8099 &
kubectl port-forward -n warehouse svc/kafka 29092:29092 &
kubectl port-forward -n warehouse svc/postgres 5442:5432 &

# start the simulator and dashboard exactly as in Option A
simulator\.venv\Scripts\python.exe simulator\producer.py
cd frontend && npm run dev
```

### Cleaning up

```bash
kind delete cluster --name warehouse-ha            # Docker-hosted cluster
KIND_EXPERIMENTAL_PROVIDER=podman kind delete cluster --name warehouse-ha   # Podman-hosted cluster
```

---

Pinot's own query console is at `http://localhost:9000/#/query` if you want to run ad-hoc SQL directly (either path).

## What to look at

- **Orders by status** — a live `GROUP BY` straight off the upsert table. Every order_id has exactly one current row; the simulator overwrites it in place as status advances.
- **Revenue by region × category** — the stream/static join: order quantities (streaming) multiplied by product prices and grouped by customer region (both from Postgres-sourced Dimension Tables), computed live via Pinot's multi-stage query engine.
- **Recent order activity** — ordered by `event_ts DESC`; demonstrates that querying the table returns current state per key, not the full event history.
- **`/loadtest`** (frontend route) — 20 simulated concurrent dashboard clients, capped at 15 in-flight requests; pairs with the table's `maxQueriesPerSecond: 15` quota to demonstrate the "limit query parallelism" mitigation from real-world Pinot operational write-ups.

## Test scenarios

1. **Cold start** — run bootstrap, confirm `orders`, `customers`, `products` all show 0 or seeded rows at `http://localhost:9000/#/query`, then start the simulator and watch counts climb within a couple of seconds.
2. **Upsert correctness** — pick an `order_id` from the dashboard's recent-activity table, query it directly in the Pinot console (`SELECT * FROM orders WHERE order_id = '...'`) across a few seconds while the simulator runs; confirm exactly one row is ever returned and its `status` advances rather than duplicating.
3. **Join correctness** — spot-check one row of "revenue by region × category" against a manual calculation from the Postgres tables (`SELECT * FROM customers WHERE region = '...'`, `SELECT * FROM products WHERE category = '...'`) and the simulator's emitted quantities.
4. **Restart resilience** (Option A) — `docker compose restart pinot-server`, confirm the dashboard keeps updating (ingestion resumes from Kafka) without re-running bootstrap.
5. **Pod failover** (Option B only) — `kubectl delete pod -n warehouse pinot-server-0`, confirm the dashboard keeps answering throughout (the other replicas of each partition cover for it) and the replacement pod rejoins automatically.
6. **Quota enforcement** (Option B only) — open `/loadtest`, hit Start, confirm some requests come back as genuine `429 TooManyRequests` once concurrent load exceeds the table's 15 QPS quota.

## Project layout

```
dashboard-poc/
  docker-compose.yml       # Option A: single-node Kafka/ZK/Pinot/Postgres
  postgres/init/           # schema + seed for customers/products (auto-run on first container start)
  pinot/
    schemas/               # Pinot schema JSON (orders, customers, products)
    tables/                # Pinot table config JSON (REALTIME upsert incl. replication/quota/task config; 2x OFFLINE dimension tables)
    jobspecs/               # batch ingestion job specs that load CSV snapshots into dimension tables
    data-exchange/          # generated CSVs land here (gitignored)
  k8s/                      # Option B: the HA path (kind + Kubernetes manifests)
    kind-cluster.yaml        # 1 control-plane + 4 worker nodes
    00-namespace.yaml .. 60-pinot-minion.yaml   # namespace, Kafka, Postgres, ZK, Controller, Server, Broker, Minion
    deploy.sh                # applies every manifest, waits for rollout -- provider-agnostic (pure kubectl)
    create-cluster-podman.sh # Podman-hosted cluster creation, then calls deploy.sh
  simulator/
    producer.py             # streams order events to Kafka, key=order_id, periodic traffic spikes
    export_dimensions.py    # snapshots Postgres -> CSV for the dimension-table load
  frontend/                 # SvelteKit dashboard (+ /loadtest page)
  scripts/bootstrap.ps1|sh  # Option A one-shot environment setup
```
