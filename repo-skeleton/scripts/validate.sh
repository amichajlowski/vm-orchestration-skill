#!/usr/bin/env bash
set -euo pipefail

check_referenced_files() {
  local missing=0
  local refs
  refs="$(grep -RhoE 'cloud-init/[A-Za-z0-9._/-]+\.ya?ml' lima/instances lima/templates 2>/dev/null | sort -u || true)"
  if [ -z "$refs" ]; then
    return 0
  fi
  while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    if [ ! -f "$ref" ]; then
      echo "[ERROR] Referenced cloud-init file does not exist: $ref"
      missing=1
    fi
  done <<< "$refs"
  if [ "$missing" -ne 0 ]; then
    echo "[ERROR] Convention: cloud-init files must live under cloud-init/ and be referenced by relative path from the repository root."
    exit 1
  fi
}

# YAML lint
if command -v yamllint >/dev/null 2>&1; then
  yamllint .
else
  echo "[WARN] yamllint not installed; skipping YAML lint"
fi

# Lima validation
if ! command -v limactl >/dev/null 2>&1; then
  echo "[ERROR] limactl not installed"
  exit 1
fi

if compgen -G "lima/templates/*.yaml" > /dev/null; then
  limactl validate lima/templates/*.yaml
fi

if compgen -G "lima/instances/*.yaml" > /dev/null; then
  limactl validate lima/instances/*.yaml
fi

# Reference checks (enforces cloud-init/ convention)
check_referenced_files

# cloud-init schema validation (host-side, optional)
if command -v cloud-init >/dev/null 2>&1; then
  for f in cloud-init/*.yaml; do
    [ -e "$f" ] || continue
    cloud-init schema --config-file "$f"
  done
  if compgen -G "cloud-init/examples/*.yaml" > /dev/null; then
    for f in cloud-init/examples/*.yaml; do
      cloud-init schema --config-file "$f"
    done
  fi
else
  echo "[WARN] cloud-init not installed on host; skipping cloud-init schema validation. Install with: brew install cloud-init"
fi

echo "[OK] Validation passed."
