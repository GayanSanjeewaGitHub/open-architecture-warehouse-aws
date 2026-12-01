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
TICK_SECONDS = 0.05  # 10x the original 0.5s tick -> ~10x event throughput


def now_epoch_millis() -> int:
    return int(time.time() * 1000)


def make_producer() -> KafkaProducer:
    return KafkaProducer(
        bootstrap_servers=BOOTSTRAP_SERVERS,
        value_serializer=lambda v: json.dumps(v).encode("utf-8"),
        linger_ms=50,
    )


def main() -> None:
    producer = make_producer()
    # order_id -> (customer_id, product_id, quantity, status_index)
    active_orders: dict[str, tuple[int, int, int, int]] = {}

    print(f"Producing to {BOOTSTRAP_SERVERS}/{TOPIC} ... Ctrl+C to stop")
    try:
        while True:
            # Start new orders
            if random.random() < NEW_ORDER_PROBABILITY:
                order_id = str(uuid.uuid4())
                customer_id = random.randint(1, NUM_CUSTOMERS)
                product_id = random.randint(1, NUM_PRODUCTS)
                quantity = random.randint(1, 20)
                active_orders[order_id] = (customer_id, product_id, quantity, 0)
                emit(producer, order_id, customer_id, product_id, quantity, STATUSES[0])

            # Advance a sample of in-flight orders to their next status
            for order_id in random.sample(list(active_orders), k=min(5, len(active_orders))):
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
    producer.send(TOPIC, value=event)
    print(f"-> {status:10s} order={order_id[:8]} customer={customer_id} product={product_id} qty={quantity}")


if __name__ == "__main__":
    main()
