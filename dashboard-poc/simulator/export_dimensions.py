"""Snapshot the static/slow-changing Postgres tables to CSV so Pinot's batch
ingestion job can load them into Dimension Tables. Static data is not
streamed through Kafka -- it's a periodic/one-off batch load by design (see
docs/pinot-use-cases.md, Use Case 1b)."""

import csv
import pathlib

import psycopg2

PG_DSN = "host=localhost port=5442 dbname=warehouse user=warehouse password=warehouse"
DATA_EXCHANGE_DIR = pathlib.Path(__file__).resolve().parent.parent / "pinot" / "data-exchange"

TABLES = {
    "customers": ["customer_id", "region", "tier"],
    "products": ["product_id", "category", "unit_price"],
}


def export_table(conn, table_name: str, columns: list[str]) -> None:
    out_dir = DATA_EXCHANGE_DIR / table_name / "rawdata"
    out_dir.mkdir(parents=True, exist_ok=True)
    out_file = out_dir / f"{table_name}.csv"

    with conn.cursor() as cur:
        cur.execute(f"SELECT {', '.join(columns)} FROM {table_name} ORDER BY 1")
        rows = cur.fetchall()

    with out_file.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerows(rows)  # no header row -- the Pinot job spec supplies column names explicitly

    print(f"Exported {len(rows)} rows -> {out_file}")


def main() -> None:
    with psycopg2.connect(PG_DSN) as conn:
        for table_name, columns in TABLES.items():
            export_table(conn, table_name, columns)


if __name__ == "__main__":
    main()
