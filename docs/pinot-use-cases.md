# Apache Pinot — Candidate Use Cases for a Sysco-Style Food Distribution Business

Research basis: published engineering case studies from companies running Apache Pinot at the hardest end of its design envelope (Uber, LinkedIn, DoorDash, Slack, Stripe), cross-referenced against Sysco's publicly known operating scale (337 smart distribution centers, 14,000+ IoT-enabled trucks, 730,000+ customer locations, existing Power BI/Crystal Reports batch dashboards, AI-driven route optimization already in flight). No public Sysco+Pinot case study exists today — the two use cases below are proposed, grounded in precedent.

## Why Pinot specifically (not Trino/Athena/Redshift)

The engineering problems below all share the same shape: a **high-cardinality dimension is mutating continuously** (a truck's position, a SKU's on-hand quantity) and needs to answer **sub-second, high-QPS queries sliced across many dimensions** (by DC, region, customer, route, SKU). That combination — continuous upsert + sub-second multi-dimensional OLAP — is specifically what Pinot was built for and what Trino/Athena (batch/append-oriented, no native upsert at this throughput) and Redshift (micro-batch, not sub-second) are not:

- Pinot is, per its own project positioning, the only open-source real-time OLAP store with native upsert support (partial and full), which is exactly the "current state of entity X" pattern both use cases below need.
- Star-tree/inverted indexes let it pre-aggregate roll-ups (DC-level, region-level, category-level) cheaply instead of scanning raw rows per query.

## Use Case 1 — Real-Time Fleet & Cold-Chain Delivery Visibility

**The hard engineering problem:** ~14,000 IoT-enabled trucks continuously stream GPS/telematics plus reefer (cold-chain) temperature sensor data. Sysco distributes perishable food, so a cold-chain temperature excursion is a food-safety/compliance event that needs to surface in seconds, not in next-day batch reports. This is simultaneously:
- A very high-frequency upsert workload — "current location/temperature/status of truck X" updates continuously per truck, across the whole fleet.
- A high-cardinality join — location/sensor data needs to be joined live against active delivery routes and order manifests to answer "which of today's deliveries are at risk" and to drive a customer-facing "where's my delivery" view across 730,000 customer locations.

**Direct precedent:**
- Uber's real-time marketplace/dispatch workload on Pinot handles over 1M writes/sec at under 500ms latency — the same "continuously-updating entity location/state, queried live" shape ([Real-time Data Infrastructure at Uber](https://arxiv.org/pdf/2104.00087), [Operating Apache Pinot @ Uber Scale](https://www.uber.com/at/en/blog/operating-apache-pinot/)).
- DoorDash tracks orders across 500+ dimensions in real time on Pinot, cutting query latency from 30-second timeouts to under 100ms — the same "operational dashboard over a live, high-cardinality stream" shape (from Pinot use-case research above).

**Business value:** cold-chain compliance alerts in seconds instead of a next-day report; dispatchers can reroute around delays while a delivery is still in progress; customers get a live delivery ETA instead of a static schedule.

## Use Case 2 — Real-Time Available-to-Promise (ATP) Inventory Across 337 Distribution Centers

**The hard engineering problem:** hundreds of thousands of SKUs across 337 DCs, with on-hand quantity mutating continuously from warehouse-management-system events (receiving, picking, cycle counts, spoilage write-offs, allocation holds). Every sales-rep quote and every e-commerce order placement needs a live answer to "can I promise this SKU, this quantity, from this DC, for this delivery window" — at the QPS of the whole sales + ordering platform, not a nightly inventory snapshot. Answering wrong in either direction is costly: a stale "in stock" creates an unfulfillable promise at scale (serious in regulated channels like hospitals/schools); a stale "out of stock" loses the sale unnecessarily.

**Direct precedent:** Uber published this almost exactly — ["Blazing Fast OLAP on Uber's Inventory and Catalog Data with Apache Pinot"](https://www.uber.com/us/en/blog/blazing-fast-olap-on-ubers-inventory-and-catalog-data-with-apache-pinot/): one of their inventory/catalog tables holds 10B+ records and handles hundreds of thousands of updates per second via Pinot's upsert path, after a JRE-11→JRE-17 runtime upgrade alone bought them a ~10x improvement in peak latency across every quantile.

**Business value:** directly extends Sysco's existing batch BI (Power BI/Crystal Reports, per the research above) into a live decision-support layer for sales reps and the ordering platform; reduces backorder/substitution friction; supports the real-time pricing/merchandising use that Sysco's own reporting already says it's investing in.

## Common Design Notes for Both

- **Ingestion:** both are upsert-heavy streams off Kafka (GPS/telemetry events; WMS inventory-change events) — fits the [open-source-first pipeline](architecture.md) already planned (Debezium/Kafka → Pinot).
- **Upsert mode:** partial upsert for both — only the mutating fields (location/temp; on-hand quantity) update per event, not a full row rewrite.
- **Indexing:** star-tree index pre-aggregated by DC/region/route for Use Case 1, by DC/category/SKU-group for Use Case 2, so roll-up queries (dispatcher dashboard, ATP summary by region) don't scan raw event-level rows.
- Both slot into [migration-plan.md](migration-plan.md) Phase 3 ("Stand Up Pinot for Real-Time Use Cases") as the two pilot workloads to validate Pinot against before wider rollout.

## Sources

- [Operating Apache Pinot @ Uber Scale](https://www.uber.com/at/en/blog/operating-apache-pinot/)
- [Real-time Data Infrastructure at Uber (arXiv)](https://arxiv.org/pdf/2104.00087)
- [Blazing Fast OLAP on Uber's Inventory and Catalog Data with Apache Pinot](https://www.uber.com/us/en/blog/blazing-fast-olap-on-ubers-inventory-and-catalog-data-with-apache-pinot/)
- [Enhancing OLAP Resilience at LinkedIn (arXiv)](https://arxiv.org/html/2603.07382)
- [Real-time Analytics at Massive Scale with Pinot (LinkedIn Engineering)](http://engineering.linkedin.com/analytics/real-time-analytics-massive-scale-pinot)
- [Empowering Real-Time Security Visibility at Slack with Apache Pinot](https://startree.ai/user-stories/empowering-real-time-security-visibility-at-slack-with-apache-pinot/)
- [Sysco — Engineer, Data Engineering (Built In job listing, infra scale figures)](https://builtin.com/job/engineer-data-engineering/9473669)
- [Sysco Software Development and IT Support (DevsData case study)](https://devsdata.com/case-studies/sysco-software-development-and-it-support/)
- [Sysco puts AI at the center of its sales rebound in Q1 (Digital Commerce 360)](https://www.digitalcommerce360.com/2025/10/31/sysco-puts-ai-at-the-center-of-its-sales-rebound-in-q1/)
