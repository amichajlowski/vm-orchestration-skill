#!/usr/bin/env bash
# vm-ip.sh — print SSH endpoint and in-guest IPv4 interfaces for a VM.
# Usage: ./scripts/vm-ip.sh <vm-name>
set -euo pipefail

VM="${1:?usage: vm-ip.sh <vm-name>}"

if ! limactl list "$VM" >/dev/null 2>&1; then
  echo "[ERROR] Unknown VM '${VM}'. Run 'task list' to see known VMs."
  exit 1
fi

STATUS="$(limactl list "$VM" --format '{{.Status}}')"
SSH_ADDRESS="$(limactl list "$VM" --format '{{.SSHAddress}}')"
SSH_PORT="$(limactl list "$VM" --format '{{.SSHLocalPort}}')"

echo "VM:           ${VM}"
echo "Status:       ${STATUS}"
echo "SSH endpoint: ${SSH_ADDRESS}:${SSH_PORT}   (host-side, port-forwarded)"

if [ "$STATUS" != "Running" ]; then
  echo
  echo "[INFO] VM is not running; cannot probe in-guest interfaces."
  exit 0
fi

echo
echo "In-guest IPv4 interfaces:"
limactl shell "$VM" -- ip -4 -br addr show 2>/dev/null \
  | awk 'NF >= 3 && $1 != "lo" { printf "  %-12s %s\n", $1, $3 }'

echo
echo "Hint: VMs on lima:shared (192.168.105.0/24) can reach each other directly on these addresses."
