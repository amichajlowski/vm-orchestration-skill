#!/usr/bin/env bash
set -euo pipefail

VM="${1:?usage: create-vm.sh <vm-name>}"
INSTANCE_FILE="lima/instances/${VM}.yaml"

# Lima's internal start timeout (default 10m) covers download + boot + boot-scripts.
# cloud-init + provision can legitimately exceed 10m on first boot. Override here.
# Caller can tune via `CREATE_TIMEOUT=45m task create VM=<name>`.
CREATE_TIMEOUT="${CREATE_TIMEOUT:-30m}"

if [ ! -f "$INSTANCE_FILE" ]; then
  echo "[ERROR] Missing instance file: $INSTANCE_FILE"
  exit 1
fi

./scripts/validate.sh
limactl start --timeout="$CREATE_TIMEOUT" "$INSTANCE_FILE"
