"""Streaming simulator: emits order-event JSON messages onto the Kafka
`orders` topic.

Two event shapes flow through the same topic and the same Pinot REALTIME
upsert table, keyed by `order_id`:
  1. A creation event (status="received") for a brand-new order_id.
  2. Status-update events for an order_id already in flight, advancing it
     through received -> picked -> packed -> shipped -> delivered.

This is what exercises Pinot's partial-upsert path: each update event
overwrites the prior row for the same order_id in place, rather than
appending a new, independent row.

IMPORTANT: every message is sent with key=order_id. With more than one
Kafka partition, Kafka's default partitioner hashes by key -- so every
event for a given order_id is guaranteed to land on the same partition.
Without this, update events for the same order_id could scatter across
partitions and break upsert correctness (each partition only sees its
own slice of a key's history).
"""

import json
import random
import time
import uuid

from kafka import KafkaProducer

BOOTSTRAP_SERVERS = "localhost:29092"
TOPIC = "orders"

STATUSES = ["received", "picked", "packed", "shipped", "delivered"]
NUM_CUSTOMERS = 200  # matches postgres/init/01_schema.sql
NUM_PRODUCTS = 100  # matches postgres/init/01_schema.sql

NEW_ORDER_PROBABILITY = 0.6  # per tick, chance of starting a brand-new order
TICK_SECONDS = 0.05  # 10x the original 0.5s tick -> ~10x baseline event throughput

# Traffic-spike simulation: every SPIKE_EVERY_SECONDS, burst a lot of extra
# new orders + status advances in one tick, then fall back to baseline.
# This is what "ingestion latency climbs under traffic spikes" (the real
# Pinot-in-production issue surfaced in docs/pinot-use-cases.md research)
# actually looks like from the producer side.
SPIKE_EVERY_SECONDS = 5
SPIKE_NEW_ORDERS = 50
SPIKE_ADVANCES = 50
NORMAL_ADVANCES = 5


def now_epoch_millis() -> int:
    return int(time.time() * 1000)


def make_producer() -> KafkaProducer:
    return KafkaProducer(
        bootstrap_servers=BOOTSTRAP_SERVERS,
        key_serializer=lambda k: k.encode("utf-8"),
        value_serializer=lambda v: json.dumps(v).encode("utf-8"),
        linger_ms=50,
    )


def main() -> None:
    producer = make_producer()
    # order_id -> (customer_id, product_id, quantity, status_index)
    active_orders: dict[str, tuple[int, int, int, int]] = {}

    tick = 0
    ticks_per_spike = max(1, round(SPIKE_EVERY_SECONDS / TICK_SECONDS))

    print(f"Producing to {BOOTSTRAP_SERVERS}/{TOPIC} ... spike every {SPIKE_EVERY_SECONDS}s ... Ctrl+C to stop")
    try:
        while True:
            is_spike = tick % ticks_per_spike == 0 and tick > 0
            tick += 1

            new_order_count = SPIKE_NEW_ORDERS if is_spike else (1 if random.random() < NEW_ORDER_PROBABILITY else 0)
            advance_count = SPIKE_ADVANCES if is_spike else NORMAL_ADVANCES

            if is_spike:
                print(f"--- traffic spike (tick {tick}): {new_order_count} new orders, up to {advance_count} advances ---")

            # Start new orders
            for _ in range(new_order_count):
                order_id = str(uuid.uuid4())
                customer_id = random.randint(1, NUM_CUSTOMERS)
                product_id = random.randint(1, NUM_PRODUCTS)
                quantity = random.randint(1, 20)
                active_orders[order_id] = (customer_id, product_id, quantity, 0)
                emit(producer, order_id, customer_id, product_id, quantity, STATUSES[0])

            # Advance a sample of in-flight orders to their next status
            for order_id in random.sample(list(active_orders), k=min(advance_count, len(active_orders))):
                customer_id, product_id, quantity, status_index = active_orders[order_id]
                if status_index >= len(STATUSES) - 1:
                    del active_orders[order_id]  # delivered -- stop tracking
                    continue
                status_index += 1
                active_orders[order_id] = (customer_id, product_id, quantity, status_index)
                emit(producer, order_id, customer_id, product_id, quantity, STATUSES[status_index])

            time.sleep(TICK_SECONDS)
    except KeyboardInterrupt:
        pass
    finally:
        producer.flush()
        producer.close()


def emit(producer: KafkaProducer, order_id: str, customer_id: int, product_id: int, quantity: int, status: str) -> None:
    event = {
        "order_id": order_id,
        "customer_id": customer_id,
        "product_id": product_id,
        "quantity": quantity,
        "status": status,
        "event_ts": now_epoch_millis(),
    }
    producer.send(TOPIC, key=order_id, value=event)


if __name__ == "__main__":
    main()
