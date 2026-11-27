# open-architecture-warehouse-aws

Vendor-agnostic data warehouse, migrating off Amazon Redshift onto an open lakehouse (S3 + Iceberg + Glue + Trino/Athena) with Apache Pinot for real-time OLAP.

- [Target architecture](docs/architecture.md)
- [Migration plan](docs/migration-plan.md)

Infrastructure will be provisioned with Terraform (not yet added — this repo currently contains the architecture/migration design docs only).