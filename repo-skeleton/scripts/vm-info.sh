#!/usr/bin/env bash
set -euo pipefail

VM="${1:?usage: vm-info.sh <vm-name>}"

echo "=== Lima instance state ==="
limactl list "$VM" || true
echo

echo "=== Guest information ==="
limactl shell "$VM" -- bash -c '
  echo "[hostname]"
  hostname
  echo
  echo "[uname]"
  uname -a
  echo
  echo "[network]"
  ip -brief addr || ip addr
  echo
  echo "[uptime]"
  uptime
' || echo "[WARN] Could not reach guest for in-VM info"
