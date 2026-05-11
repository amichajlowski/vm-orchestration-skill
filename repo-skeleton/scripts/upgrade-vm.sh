#!/usr/bin/env bash
# Upgrade installed packages inside a Lima VM.
#
# Scope is intentionally narrow: apt-get update, dist-upgrade, autoremove.
# No package additions, no config changes, no service edits.
# All declared packages and configuration remain governed by
# cloud-init/<vm>.yaml and lima/instances/<vm>.yaml — this script only
# advances installed package versions to current.
#
# Audit trail: this script is the only sanctioned SSH-driven mutation
# verb. It exists because cloud-init's package_upgrade only runs at
# first boot or rebuild; mid-cycle security upgrades on a long-lived VM
# would otherwise force a full destroy+recreate.
set -euo pipefail

VM="${1:?usage: upgrade-vm.sh <vm-name>}"

if ! limactl list --format '{{.Name}}' | grep -qx "$VM"; then
  echo "[ERROR] VM '$VM' not found." >&2
  exit 1
fi

STATUS="$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null || true)"
if [[ "$STATUS" != "Running" ]]; then
  echo "[ERROR] VM '$VM' is not running (status: $STATUS). Start it first: task start VM=$VM" >&2
  exit 1
fi

echo "[INFO] Upgrading packages on '$VM'..."
limactl shell "$VM" -- sudo bash -c '
  set -eux
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold dist-upgrade
  apt-get -y autoremove --purge
  apt-get -y autoclean
  echo "$(date -u +%FT%TZ) upgrade completed" >> /var/log/linux-ai-lab-upgrades.log
'

echo "[OK] Upgrade complete on '$VM'."
echo "[INFO] If a kernel or libc was upgraded, reboot the guest:"
echo "       limactl stop '$VM' && limactl start '$VM'"
