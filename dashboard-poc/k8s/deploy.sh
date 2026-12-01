#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

echo "==> Applying namespace"
kubectl apply -f 00-namespace.yaml

echo "==> Creating postgres-init ConfigMap from ../postgres/init/01_schema.sql"
kubectl create configmap postgres-init \
  --from-file=../postgres/init/01_schema.sql \
  -n warehouse --dry-run=client -o yaml | kubectl apply -f -

echo "==> Applying Kafka, Postgres, ZooKeeper, Pinot controller/server/broker"
kubectl apply -f 10-kafka.yaml
kubectl apply -f 11-postgres.yaml
kubectl apply -f 20-zookeeper.yaml
kubectl apply -f 30-pinot-controller.yaml
kubectl apply -f 40-pinot-server.yaml
kubectl apply -f 50-pinot-broker.yaml

echo "==> Waiting for rollouts"
kubectl rollout status deployment/kafka -n warehouse --timeout=180s
kubectl rollout status deployment/postgres -n warehouse --timeout=180s
kubectl rollout status statefulset/zookeeper -n warehouse --timeout=180s
kubectl rollout status statefulset/pinot-controller -n warehouse --timeout=180s
kubectl rollout status statefulset/pinot-server -n warehouse --timeout=300s
kubectl rollout status deployment/pinot-broker -n warehouse --timeout=180s

echo "==> Done. Pods:"
kubectl get pods -n warehouse -o wide
