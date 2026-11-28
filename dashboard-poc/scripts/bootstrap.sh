#!/usr/bin/env bash
set -euo pipefail

# On Git Bash/MSYS (Windows), disable automatic POSIX->Windows path conversion --
# otherwise arguments like /opt/kafka/bin/kafka-topics.sh get silently rewritten
# into a Windows path before reaching `docker exec`. No effect on Linux/macOS.
export MSYS_NO_PATHCONV=1

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

echo "==> Starting infra (docker compose)"
docker compose up -d

wait_healthy() {
    local name="$1"
    local timeout="${2:-180}"
    local elapsed=0
    echo "    waiting for $name ..."
    while true; do
        status="$(docker inspect --format '{{.State.Health.Status}}' "$name" 2>/dev/null || true)"
        if [ "$status" = "healthy" ]; then return 0; fi
        if [ "$elapsed" -ge "$timeout" ]; then
            echo "ERROR: $name did not become healthy within ${timeout}s" >&2
            exit 1
        fi
        sleep 3
        elapsed=$((elapsed + 3))
    done
}

echo "==> Waiting for containers to be healthy"
wait_healthy wd-kafka
wait_healthy wd-postgres
wait_healthy wd-pinot-controller

echo "==> Creating Kafka topic 'orders'"
docker exec wd-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --if-not-exists --topic orders --partitions 1 --replication-factor 1

echo "==> Registering Pinot schemas"
for schema in customers products orders; do
    curl -s -X POST -H "Content-Type: application/json" \
        -d "@pinot/schemas/${schema}-schema.json" http://localhost:9000/schemas >/dev/null
done

echo "==> Registering Pinot tables"
for table in customers products orders; do
    curl -s -X POST -H "Content-Type: application/json" \
        -d "@pinot/tables/${table}-table.json" http://localhost:9000/tables >/dev/null
done

echo "==> Setting up Python simulator virtualenv"
if [ ! -d "simulator/.venv" ]; then
    python3 -m venv simulator/.venv
fi
simulator/.venv/bin/pip install -q -r simulator/requirements.txt

echo "==> Exporting dimension snapshots from Postgres"
simulator/.venv/bin/python simulator/export_dimensions.py

echo "==> Loading dimension tables into Pinot"
docker exec wd-pinot-controller bin/pinot-admin.sh LaunchDataIngestionJob -jobSpecFile /pinot-data/jobspecs/customers-ingestion-job.yaml
docker exec wd-pinot-controller bin/pinot-admin.sh LaunchDataIngestionJob -jobSpecFile /pinot-data/jobspecs/products-ingestion-job.yaml

cat <<'EOF'

==> Bootstrap complete.
    Start the stream simulator:  simulator/.venv/bin/python simulator/producer.py
    Pinot query console:         http://localhost:9000/#/query
    Frontend dashboard (once scaffolded): cd frontend; npm install; npm run dev
EOF
