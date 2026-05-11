#!/usr/bin/env bash
# vm-ssh-config.sh — print path + contents of a VM's generated SSH config.
# Usage: ./scripts/vm-ssh-config.sh <vm-name>
#
# Lima writes a per-instance ssh.config under ~/.lima/<name>/ssh.config that
# is regenerated on every `limactl start`. Use it directly with `ssh -F` or
# `Include` it from ~/.ssh/config.
set -euo pipefail

VM="${1:?usage: vm-ssh-config.sh <vm-name>}"

if ! limactl list "$VM" >/dev/null 2>&1; then
  echo "[ERROR] Unknown VM '${VM}'. Run 'task list' to see known VMs."
  exit 1
fi

SSH_CONFIG="$(limactl list "$VM" --format '{{.SSHConfigFile}}')"

if [ -z "$SSH_CONFIG" ] || [ ! -f "$SSH_CONFIG" ]; then
  echo "[ERROR] No SSH config file recorded for '${VM}'."
  echo "[INFO]  Lima generates it on `limactl start`; start the VM first."
  exit 1
fi

echo "Path: ${SSH_CONFIG}"
echo
echo "Use directly:"
echo "  ssh -F ${SSH_CONFIG} lima-${VM}"
echo
echo "Or add to ~/.ssh/config:"
echo "  Include ${SSH_CONFIG}"
echo
echo "----- ${SSH_CONFIG} -----"
cat "$SSH_CONFIG"
