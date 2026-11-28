-- Static/slow-changing reference data. These are the "dimension" side of the
-- join: small, infrequently-updated tables that get snapshotted into Pinot
-- Dimension Tables (not streamed) for low-latency joins against the fast
-- order-event stream.

CREATE TABLE customers (
    customer_id   INTEGER PRIMARY KEY,
    region        TEXT NOT NULL,
    tier          TEXT NOT NULL  -- e.g. standard / priority / strategic
);

CREATE TABLE products (
    product_id    INTEGER PRIMARY KEY,
    category      TEXT NOT NULL,
    unit_price    NUMERIC(10, 2) NOT NULL
);

INSERT INTO customers (customer_id, region, tier)
SELECT
    gs AS customer_id,
    (ARRAY['north', 'south', 'east', 'west'])[1 + floor(random() * 4)::int] AS region,
    (ARRAY['standard', 'priority', 'strategic'])[1 + floor(random() * 3)::int] AS tier
FROM generate_series(1, 200) AS gs;

INSERT INTO products (product_id, category, unit_price)
SELECT
    gs AS product_id,
    (ARRAY['produce', 'dairy', 'frozen', 'dry_goods', 'beverages'])[1 + floor(random() * 5)::int] AS category,
    round((random() * 95 + 5)::numeric, 2) AS unit_price
FROM generate_series(1, 100) AS gs;
