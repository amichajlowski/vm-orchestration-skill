#!/usr/bin/env bash
set -euo pipefail

VM="${1:?usage: wait-for-ssh.sh <vm-name>}"
TIMEOUT="${TIMEOUT:-120}"
INTERVAL="${INTERVAL:-5}"
START="$(date +%s)"

echo "[INFO] Waiting for VM '${VM}' shell readiness for up to ${TIMEOUT}s..."

while true; do
  if limactl shell "$VM" -- true >/dev/null 2>&1; then
    echo "[INFO] VM '${VM}' is reachable."
    exit 0
  fi
  NOW="$(date +%s)"
  ELAPSED="$((NOW - START))"
  if [ "$ELAPSED" -ge "$TIMEOUT" ]; then
    echo "[ERROR] VM '${VM}' did not become reachable within ${TIMEOUT}s."
    echo "[INFO] Leaving VM intact for inspection."
    limactl list || true
    exit 1
  fi
  sleep "$INTERVAL"
done
