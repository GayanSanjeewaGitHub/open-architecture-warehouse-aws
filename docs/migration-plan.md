# Migration Plan: Redshift → Vendor-Agnostic Lakehouse + Apache Pinot

See [architecture.md](architecture.md) for the target design this plan migrates toward.

```mermaid
flowchart LR
    P0[Phase 0\nAssess & inventory] --> P1[Phase 1\nDual-write to S3/Iceberg]
    P1 --> P2[Phase 2\nStand up Trino/Athena\n+ validate parity]
    P2 --> P3[Phase 3\nStand up Pinot\nfor real-time use cases]
    P3 --> P4[Phase 4\nCut over BI/consumers]
    P4 --> P5[Phase 5\nDecommission Redshift\nor downgrade to Spectrum-only]
```

## Phase 0 — Assessment & Inventory

- Catalog every Redshift object in use: tables, views, materialized views, UDFs, stored procedures, WLM queue config.
- Identify RA3-specific or Spectrum-specific usage that has no direct Iceberg/Trino/Pinot equivalent.
- Classify every downstream consumer (BI tool, scheduled job, ad-hoc analyst query, user-facing dashboard) by latency requirement — this determines whether it ends up served by Trino/Athena (batch) or Pinot (real-time).
- Output: an inventory doc + a consumer-to-target-engine mapping. Nothing is migrated in this phase.

## Phase 1 — Land Data in S3/Iceberg (Dual-Write)

- Stand up S3 buckets, Glue Catalog (or chosen catalog), Iceberg table definitions mirroring the Redshift schemas being migrated.
- Add dual-write: existing ingestion continues writing to Redshift; a parallel path (CDC or batch export) also lands the same data in Iceberg.
- No consumers are repointed yet — this phase only proves the pipeline lands correct, complete data.

## Phase 2 — Stand Up Batch Query Layer + Validate Parity

- Stand up Athena or a self-managed Trino cluster against the Glue Catalog.
- Run the existing Redshift query/report suite against both systems and diff results (row counts, aggregates, sampled row-level diffs).
- Fix discrepancies (type coercion differences, NULL handling, timezone handling are the common culprits between Redshift and Trino/Iceberg).
- Exit criteria: parity on a defined set of critical queries/reports, sustained over a soak period (e.g. 1-2 weeks of daily parity checks).

## Phase 3 — Stand Up Pinot for Real-Time Use Cases

- Pilot workloads: see [pinot-use-cases.md](pinot-use-cases.md) for the two candidate use cases (real-time fleet/cold-chain delivery visibility; real-time available-to-promise inventory) this phase validates Pinot against.
- Stand up Pinot cluster (hosting choice per the open decision in architecture.md).
- Wire the streaming backbone (Kafka/MSK or Kinesis) to feed Pinot tables for the consumers classified as real-time in Phase 0.
- Validate latency and correctness against current real-time/near-real-time Redshift queries (if any exist today) or against the source stream directly.

## Phase 4 — Cut Over BI/Consumers

- Repoint consumers one at a time per the Phase 0 mapping: batch/historical → Trino/Athena, real-time → Pinot.
- Keep Redshift Spectrum available over the Iceberg tables during this phase as a safety net for anything not yet repointed.
- Roll back a given consumer to Redshift directly if parity breaks post-cutover; this phase is reversible per-consumer, not all-or-nothing.

## Phase 5 — Decommission Redshift (or Downgrade)

- Once all consumers are migrated and stable, choose:
  - **Full decommission** — tear down the Redshift cluster entirely.
  - **Downgrade to Spectrum-only** — keep a minimal Redshift Serverless endpoint alive only as a Spectrum query layer, if some consumers specifically need Redshift's SQL surface.
- Stop dual-write from Phase 1 once decommissioned.

## Risks & Open Questions

- **Feature gaps**: RA3-specific storage behavior, WLM queue semantics, and any stored procedures/UDFs have no direct equivalent in Trino/Pinot — these need bespoke handling identified in Phase 0, not discovered mid-migration.
- **Catalog choice**: Glue vs. self-hosted Iceberg REST catalog — affects how "vendor-agnostic" the final system really is (see architecture.md).
- **Streaming backbone**: MSK vs. Kinesis — portability vs. ops simplicity.
- **Pinot ops ownership**: self-managed vs. managed (e.g. StarTree Cloud) — decide before Phase 3 so the team isn't learning Pinot operations and migrating in parallel.
- **Local test fidelity**: PostgreSQL and LocalStack approximate but do not fully replicate Redshift behavior (see architecture.md) — budget for a real AWS sandbox account for Phase 2 parity testing, since that's where fidelity matters most.
