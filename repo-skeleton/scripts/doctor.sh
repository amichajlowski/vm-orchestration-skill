#!/usr/bin/env bash
# doctor.sh — host preflight for the linux-ai-lab repo.
# Read-only: checks tools, paths, and permissions; never installs or mutates.
set -uo pipefail

PASS=0
FAIL=0
WARN=0

ok()    { printf "  [ ok ]  %s\n" "$*"; PASS=$((PASS + 1)); }
warn()  { printf "  [warn]  %s\n" "$*"; WARN=$((WARN + 1)); }
fail()  { printf "  [FAIL]  %s\n" "$*"; FAIL=$((FAIL + 1)); }
info()  { printf "          %s\n" "$*"; }

section() {
  printf "\n=== %s ===\n" "$1"
}

# --- Platform ---

section "Platform"
if [ "$(uname -s)" = "Darwin" ]; then
  ok "macOS detected: $(sw_vers -productVersion 2>/dev/null || echo unknown)"
else
  fail "Not running on macOS — this repo targets Apple Silicon."
fi

ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
  ok "Apple Silicon (arm64)"
else
  warn "Non-arm64 host (${ARCH}). Repo defaults assume Apple Silicon; ARM64 guests will run via slower software emulation."
fi

# --- Required CLIs ---

section "Required CLIs"
if command -v limactl >/dev/null 2>&1; then
  ok "limactl: $(limactl --version 2>/dev/null | head -n1)"
else
  fail "limactl not found. Install with: brew install lima"
fi

if command -v task >/dev/null 2>&1; then
  ok "task: $(task --version 2>/dev/null | head -n1)"
else
  fail "task not found. Install with: brew install go-task"
fi

if command -v yamllint >/dev/null 2>&1; then
  ok "yamllint: $(yamllint --version 2>/dev/null)"
else
  warn "yamllint not found. validate.sh will skip lint. Install with: brew install yamllint"
fi

if command -v cloud-init >/dev/null 2>&1; then
  ok "cloud-init CLI present (host-side schema check enabled)."
else
  warn "cloud-init CLI not on host — validate.sh skips host schema check. Schema still runs in-guest at first boot."
fi

# --- socket_vmnet (required for `lima: shared` networking) ---

section "socket_vmnet (cross-VM networking)"
SOCKET_VMNET_BIN="/opt/socket_vmnet/bin/socket_vmnet"
if [ -x "$SOCKET_VMNET_BIN" ]; then
  ok "binary present at /opt/socket_vmnet/bin/socket_vmnet"
  OWNER="$(/usr/bin/stat -f '%Su:%Sg' /opt/socket_vmnet 2>/dev/null || echo unknown)"
  if [ "$OWNER" = "root:wheel" ]; then
    ok "/opt/socket_vmnet ownership: root:wheel"
  else
    fail "/opt/socket_vmnet ownership is '${OWNER}', expected 'root:wheel'."
    info "Fix: sudo chown -R root:wheel /opt/socket_vmnet"
  fi
else
  fail "socket_vmnet not found at /opt/socket_vmnet/bin/socket_vmnet."
  info "Install steps:"
  info "  brew install socket_vmnet"
  info "  sudo cp -RL /opt/homebrew/opt/socket_vmnet /opt/socket_vmnet"
  info "  sudo chown -R root:wheel /opt/socket_vmnet"
fi

if [ -f /etc/sudoers.d/lima ]; then
  ok "/etc/sudoers.d/lima present"
else
  fail "/etc/sudoers.d/lima missing — Lima cannot launch socket_vmnet."
  info "Fix:"
  info "  limactl sudoers > /tmp/lima-sudoers"
  info "  sudo install -o root -m 0440 /tmp/lima-sudoers /etc/sudoers.d/lima"
fi

# --- Lima state ---

section "Lima state"
if [ -d "${HOME}/.lima" ]; then
  VM_COUNT="$(find "${HOME}/.lima" -mindepth 1 -maxdepth 1 -type d ! -name '_*' | wc -l | tr -d ' ')"
  ok "~/.lima exists (${VM_COUNT} VM directories)"
else
  warn "~/.lima not present yet — no VMs created on this host."
fi

CACHE_DIR="${HOME}/Library/Caches/lima"
if [ -d "$CACHE_DIR" ]; then
  CACHE_SIZE="$(du -sh "$CACHE_DIR" 2>/dev/null | awk '{print $1}')"
  info "Cloud image cache: ${CACHE_SIZE} at ${CACHE_DIR}"
fi

# --- Repo location ---

section "Repo location"
if [ -f Taskfile.yml ] && [ -d lima/instances ] && [ -d cloud-init ]; then
  ok "cwd looks like the linux-ai-lab repo root"
else
  fail "cwd does not look like the linux-ai-lab repo root."
  info "Run this from <repo>/linux-ai-lab/ (where Taskfile.yml lives)."
fi

# --- Summary ---

section "Summary"
printf "  passed: %d   warnings: %d   failures: %d\n" "$PASS" "$WARN" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  echo "  status: NOT READY — fix the failures above before running task verbs."
  exit 1
fi
if [ "$WARN" -gt 0 ]; then
  echo "  status: usable, with warnings."
  exit 0
fi
echo "  status: ready."
