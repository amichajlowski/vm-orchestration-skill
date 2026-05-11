#!/usr/bin/env bash
# vm-logs.sh — read-only diagnostic tail of a VM's host-side logs.
# Usage: ./scripts/vm-logs.sh <vm-name> [tail-lines]
set -euo pipefail

VM="${1:?usage: vm-logs.sh <vm-name> [tail-lines]}"
LINES="${2:-200}"
LIMA_DIR="${HOME}/.lima/${VM}"

if [ ! -d "$LIMA_DIR" ]; then
  echo "[ERROR] No Lima state directory at ${LIMA_DIR}."
  echo "[INFO]  Either the VM was never created, or its name differs."
  echo "[INFO]  Run 'task list' to see known VMs."
  exit 1
fi

echo "==============================================================="
echo " VM: ${VM}"
echo " State dir: ${LIMA_DIR}"
echo " Showing last ${LINES} lines of each available log."
echo "==============================================================="

show_log() {
  local label="$1"
  local path="$2"
  if [ -f "$path" ]; then
    local size
    size="$(wc -c < "$path" | tr -d ' ')"
    echo
    echo "----- ${label}  (${path}, ${size} bytes) -----"
    tail -n "$LINES" "$path" || true
  else
    echo
    echo "----- ${label}  (not present: ${path}) -----"
  fi
}

# Lima writes serial output to serial*.log; numbering varies by backend.
for log in "$LIMA_DIR"/serial*.log; do
  [ -e "$log" ] || continue
  show_log "$(basename "$log")" "$log"
done

show_log "ha.stderr.log"     "${LIMA_DIR}/ha.stderr.log"
show_log "ha.stdout.log"     "${LIMA_DIR}/ha.stdout.log"
show_log "limactl.stderr.log" "${LIMA_DIR}/limactl.stderr.log"
show_log "lima.yaml"         "${LIMA_DIR}/lima.yaml"

echo
echo "==============================================================="
echo " For in-guest cloud-init logs (only if the VM is reachable):"
echo "   limactl shell ${VM} -- sudo tail -n ${LINES} /var/log/cloud-init-output.log"
echo "   limactl shell ${VM} -- sudo tail -n ${LINES} /var/log/cloud-init.log"
echo "==============================================================="
