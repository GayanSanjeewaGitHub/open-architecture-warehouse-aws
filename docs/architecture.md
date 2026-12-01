# Open Architecture Warehouse — Target Architecture

## Goals

1. **Vendor-agnostic** — no single proprietary engine owns the data. Storage format and catalog should be swappable without a rewrite.
2. **Dual workload support** — large-scale batch/historical analytics *and* sub-second real-time OLAP from the same underlying data.
3. **Incremental migration off Redshift** — no flag-day cutover; old and new systems run side by side until parity is proven.
4. **Cheap, realistic local dev loop** — engineers shouldn't need a live AWS account to iterate on SQL/schema changes.

## Open-Source-First Path (Sequential)

Data flows through the stack in this order. Each stage is marked by how replaceable it actually is:

- 🟢 **OSS, self-hosted** — no vendor tie at all
- 🔵 **Interface-level commodity** — the product name is a vendor's, but the *protocol/API* is implemented by multiple open projects, so switching vendors later is a data copy, not a rewrite
- 🟡 **AWS-managed fallback** — only used if the ops cost of self-hosting the OSS option isn't worth it; always swappable back to the 🟢 option because the API is the same

```mermaid
flowchart LR
    S[1. Sources\nOLTP / events / feeds] --> CDC
    CDC["2. CDC/ingestion\nDebezium 🟢"] --> K
    K["3. Streaming\nKafka 🟢 / MSK 🟡"] --> OBJ
    OBJ["4. Object storage\nS3 API 🔵"] --> ICE
    ICE["5. Table format\nApache Iceberg 🟢"] --> CAT
    CAT["6. Catalog\nIceberg REST Catalog\nor Hive Metastore 🟢\n(Glue 🟡 fallback)"] --> ENG
    ENG["7. Batch engine\nTrino 🟢\n(Athena 🟡 fallback)"] --> BI1[BI / ad-hoc SQL]
    K --> PINOT["8. Real-time OLAP\nApache Pinot 🟢"] --> BI2[Real-time dashboards]
    CAT --> DBT["9. Transform\ndbt-core 🟢"]
    DBT --> ORCH["10. Orchestration\nApache Airflow 🟢"]
    ORCH --> ENG
```

1. **Sources** — existing OLTP DBs, app event streams, third-party feeds. No change.
2. **CDC / ingestion — Debezium (🟢)**. Streams row-level DB changes into Kafka without touching source systems.
3. **Streaming backbone — Kafka (🟢)**. Self-host on EKS/EC2 for zero vendor tie, or run on Amazon MSK (🟡) — MSK speaks the standard Kafka protocol, so clients, Pinot, and tooling don't know the difference and a later move off MSK is just a broker migration.
4. **Object storage — S3 API (🔵)**. The API, not the vendor, is what matters: MinIO, Ceph RGW, and SeaweedFS all implement it. Standardizing on the S3 *interface* costs nothing — moving the bytes to a different vendor's object store later doesn't touch anything above this layer.
5. **Table format — Apache Iceberg (🟢)**. Open spec (Apache Software Foundation), read/written natively by Trino, Spark, Flink, Pinot connectors, and most warehouses if ever needed.
6. **Catalog — Iceberg REST Catalog or self-hosted Hive Metastore (🟢)**, primary choice for full neutrality. Glue Data Catalog (🟡) is a Hive-Metastore-compatible drop-in fallback if self-hosting the catalog isn't worth the ops — same API, so the engines above don't care which one is running.
7. **Batch SQL engine — Trino, self-hosted (🟢)**, primary. Amazon Athena (🟡) is a serverless managed fork of Trino — acceptable as a low-ops fallback, with the understanding it's the one piece here that can't be trivially self-hosted elsewhere.
8. **Real-time OLAP — Apache Pinot (🟢)**. Reads directly off the Kafka stream for sub-second queries; no AWS-managed equivalent exists, so this one's open-source by default.
9. **Transform — dbt-core (🟢)**. SQL transformations versioned as code, engine-agnostic (runs against Trino).
10. **Orchestration — Apache Airflow (🟢)**. Schedules the CDC → transform → publish pipeline.

Net effect: the only two AWS-named products in the primary path are S3 (commodity API, not a lock-in) and, optionally, MSK (standard Kafka protocol, not a lock-in). Glue and Athena are explicitly fallbacks, not defaults — see the Layer choices table below for when they're still the pragmatic call.

## Current State

```mermaid
flowchart LR
    subgraph Sources
        A[OLTP DBs]
        B[App events]
        C[3rd-party feeds]
    end
    A --> R[(Amazon Redshift)]
    B --> R
    C --> R
    R --> BI[BI / Dashboards]
```

Everything — storage, compute, and serving — is coupled inside Redshift. Storage format is proprietary; any engine swap means a full data re-export.

## Target State

```mermaid
flowchart TB
    subgraph Sources
        A[OLTP DBs]
        B[App events]
        C[3rd-party feeds]
    end

    CDC[Debezium CDC]

    subgraph Streaming
        K["Kafka\n(self-managed, or MSK fallback)"]
    end

    subgraph Lake["Open Storage Layer"]
        S3[("S3 API\n(commodity interface)")]
        ICE[Apache Iceberg tables]
        CAT["Hive Metastore / Iceberg REST Catalog\n(Glue = AWS-managed fallback)"]
    end

    subgraph Batch["Batch / Historical Query"]
        TRINO["Trino, self-managed\n(Athena = AWS-managed fallback)"]
    end

    subgraph RealTime["Real-Time OLAP"]
        PINOT[Apache Pinot]
    end

    RS[Redshift Spectrum\n- transition only, retired in final phase -]

    A --> CDC
    B --> K
    C --> K
    CDC --> K
    K --> S3
    S3 --> ICE
    ICE --> CAT
    CAT --> TRINO
    CAT --> RS
    K --> PINOT

    TRINO --> BI1[BI / Ad-hoc SQL]
    RS --> BI1
    PINOT --> BI2[Real-time dashboards / user-facing analytics]
```

### Layer choices and why

| Layer | Primary (OSS) | Fallback | Why |
|---|---|---|---|
| Object storage | S3 API | — | Not a real choice point: MinIO/Ceph/SeaweedFS all speak the same API, so this is a commodity interface regardless of which vendor hosts it. |
| Table format | Apache Iceberg | — | Open spec, engine-agnostic (Trino, Spark, Flink, Pinot connectors). Avoids re-exporting data to change query engines later. No AWS-proprietary alternative needed. |
| Catalog | Self-hosted Hive Metastore / Iceberg REST Catalog | AWS Glue Data Catalog | Glue is Hive-Metastore-API-compatible, so it's a transparent swap-in if self-hosting the catalog isn't worth the ops — but it is the one AWS-managed service in this layer, so treat it as a fallback, not the default. |
| Batch SQL engine | Trino (self-managed on EKS/EC2) | Amazon Athena (serverless Trino fork) | Self-hosting Trino keeps the full query layer vendor-neutral; Athena trades that neutrality for zero ops. |
| Real-time OLAP | Apache Pinot | — | Purpose-built for sub-second queries over high-ingest streaming data — the use case Redshift/Trino/Athena aren't designed for. No AWS-managed equivalent exists. |
| Streaming backbone | Kafka (self-managed) | Amazon MSK | MSK speaks the standard Kafka protocol, so it's swappable without touching producers/consumers — genuinely low-risk as a fallback. Kinesis is intentionally dropped from this plan: it's a proprietary API with no open equivalent, so it would be a real lock-in point. |
| CDC / ingestion | Debezium | — | OSS, reads DB change logs directly; no managed-service tie. |
| Transform | dbt-core | — | OSS, versioned SQL transforms that run against Trino regardless of who hosts it. |
| Orchestration | Apache Airflow | — | OSS, runs anywhere (EKS, EC2, on-prem). |
| Legacy bridge | Redshift Spectrum | — | Transition-only: lets existing Redshift consumers query the new Iceberg tables before they're repointed. Retired in the final migration phase — see [migration-plan.md](migration-plan.md). |

## Local Dev / Test Strategy

AWS does not ship an official local/offline Redshift. Options evaluated:

1. **PostgreSQL in Docker** — Redshift's SQL dialect descends from Postgres 8.0.2, so plain PostgreSQL is a reasonable stand-in for DDL/DML and query-logic unit tests. It **cannot** faithfully emulate Redshift-specific behavior: distribution keys/sort keys, WLM queueing, RA3 node storage, or Spectrum. Use it for SQL-logic tests only.
2. **LocalStack** — Community edition emulates S3, Glue, IAM, Kinesis — enough to test the Iceberg/Glue/streaming wiring locally. Redshift emulation itself is LocalStack **Pro**-only, so plan around that gap rather than relying on it.
3. **Apache Pinot's own `docker-compose` quickstart** — this is a full, faithful local cluster (controller, broker, server, ZooKeeper) provided upstream. No stand-in needed for Pinot.

**Recommendation:** Postgres container for SQL-logic tests + LocalStack for S3/Glue/stream wiring tests + Pinot's official docker-compose for Pinot tests. Reserve a real AWS sandbox account for anything that depends on genuine Redshift behavior (WLM, RA3, Spectrum), since no local emulator reproduces that faithfully.

## Open Decisions

With the OSS-first stance above, the remaining questions are ops-cost tradeoffs, not vendor questions:

- **Catalog ops**: self-hosted Hive Metastore/Iceberg REST catalog (default) vs. Glue fallback — who runs/patches the metastore?
- **Trino ops**: self-managed on EKS/EC2 (default) vs. Athena fallback — same question for the query engine.
- **Pinot hosting**: self-managed on EKS/EC2 vs. a managed offering (e.g. StarTree Cloud) — depends on who owns ongoing ops.
- **Which Redshift features are actually in use today** (RA3-specific storage, WLM queues, UDFs, stored procedures) — needs an inventory pass before cutover; see [migration-plan.md](migration-plan.md).



┌─────────────────────┐
│   simulator/         │
│   producer.py         │  order events (JSON)
│   (Python)            ├────────────────────────┐
└─────────────────────┘                         │
                                                  ▼
┌─────────────────────┐              ┌───────────────────────────┐
│   Postgres :5442      │              │  Kafka topic: orders        │
│   customers, products │              │  (localhost:29092)          │
└──────────┬────────────┘              └──────────────┬────────────┘
           │ export_dimensions.py                       │ consume
           │ (CSV snapshot)                              │
           ▼                                            ▼
┌─────────────────────┐              ┌───────────────────────────┐
│  pinot-admin.sh        │              │  Pinot REALTIME table       │
│  LaunchDataIngestionJob │ ───────────▶│  orders                      │
│  (batch load)           │   loads    │  (partial upsert by          │
└─────────────────────┘    into      │   order_id + inverted idx)   │
                              ▼            └──────────────┬────────────┘
                   ┌───────────────────────────┐          │
                   │  Pinot Dimension Tables      │          │
                   │  customers, products          │          │
                   │  (replicated to every server) │          │
                   └──────────────┬────────────┘          │
                                  │                         │
                                  └──────────┬──────────────┘
                                             ▼
                              ┌───────────────────────────┐
                              │  Pinot Broker :8099           │
                              │  multi-stage query engine     │
                              │  JOIN orders ⋈ customers      │
                              │           ⋈ products          │
                              └──────────────┬────────────┘
                                             │ SQL over HTTP
                                             ▼
                              ┌───────────────────────────┐
                              │  SvelteKit /api/stats         │
                              │  (server-side, :5173)         │
                              └──────────────┬────────────┘
                                             │ JSON, polled every 2s
                                             ▼
                              ┌───────────────────────────┐
                              │  Dashboard UI                 │
                              │  http://localhost:5173        │
                              │  - orders by status            │
                              │  - revenue by region×category │
                              │  - recent order activity       │
                              └───────────────────────────┘
