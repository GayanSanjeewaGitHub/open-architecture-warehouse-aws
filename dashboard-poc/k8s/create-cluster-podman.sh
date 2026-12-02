#!/usr/bin/env bash
# Podman counterpart to the Docker-based kind setup. Nothing about the
# existing Docker path changes -- this is an additional entry point for
# whoever doesn't have (or doesn't want) Docker installed.
#
# kind's Podman support is a provider swap, not a different cluster: the
# same k8s/kind-cluster.yaml and k8s/deploy.sh are reused unmodified. Only
# the container runtime hosting the kind "nodes" is different.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

if ! command -v podman >/dev/null 2>&1; then
    echo "ERROR: podman not found on PATH. Install Podman (and Podman Desktop on Windows/Mac)" >&2
    echo "       before running this script." >&2
    exit 1
fi

# On Windows/Mac, Podman needs its own VM, same role as Docker Desktop's
# WSL2 backend for the Docker path. Start it if it isn't already running.
if podman machine list --format '{{.Name}}' >/dev/null 2>&1; then
    if ! podman machine list --format '{{.Running}}' | grep -q true; then
        echo "==> Starting podman machine"
        podman machine start
    fi
fi

echo "==> Creating kind cluster via the Podman provider"
# Only cluster create/delete need to know which provider is hosting the
# nodes -- kubectl and deploy.sh just talk to the Kubernetes API via the
# kubeconfig kind already wrote, regardless of what's underneath.
export KIND_EXPERIMENTAL_PROVIDER=podman
kind create cluster --config kind-cluster.yaml
kubectl wait --for=condition=Ready nodes --all --timeout=120s

echo "==> Cluster is up on Podman. Deploying the stack (same deploy.sh as the Docker path, unchanged)"
bash deploy.sh

cat <<'EOF'

==> Done. From here on, use `kubectl` as normal -- it talks to the Kubernetes
    API either way and doesn't know or care whether Docker or Podman is
    hosting the node containers underneath it.

    If you later need to exec/cp/load images into a node or pod directly
    (bypassing kubectl), use `podman` instead of `docker` for those specific
    commands -- e.g. `podman exec <container> ...` instead of
    `docker exec <container> ...`. Everything that goes through kubectl
    (port-forward, exec into a *pod*, apply, logs) is unaffected either way.
EOF
