#!/usr/bin/env bash
set -euo pipefail

VM="${1:?usage: delete-vm.sh <vm-name>}"
limactl delete "$VM" --force
