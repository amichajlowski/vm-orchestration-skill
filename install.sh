#!/usr/bin/env bash
# Installer for the linux-ai-lab skill + companion repo skeleton.
#
# Usage:
#   ./install.sh [--repo-dir PATH] [--skill-dir PATH] [--skip-brew] [--skip-skill] [--skip-repo]
#
# Defaults:
#   --skill-dir   ~/.claude/skills/linux-ai-lab
#   --repo-dir    ~/Tools/vm-orchestration/linux-ai-lab
#
# What it does:
#   1. Verifies macOS + Apple Silicon (arm64).
#   2. Installs Homebrew deps: lima, go-task, sops, age (idempotent).
#   3. Installs socket_vmnet to /opt/socket_vmnet with the privileged
#      ownership Lima requires + writes /etc/sudoers.d/lima.
#   4. Copies the skill into the Claude skills dir.
#   5. Materializes the repo skeleton at --repo-dir (preserves existing
#      cloud-init/<name>.yaml and lima/instances/<name>.yaml if present).
#   6. Re-creates the lima/instances/cloud-init -> ../../cloud-init symlink.
#
# Re-running is safe.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"

SKILL_DIR_DEFAULT="$HOME/.claude/skills/linux-ai-lab"
REPO_DIR_DEFAULT="$HOME/Tools/vm-orchestration/linux-ai-lab"

SKILL_DIR="$SKILL_DIR_DEFAULT"
REPO_DIR="$REPO_DIR_DEFAULT"
SKIP_BREW=0
SKIP_SKILL=0
SKIP_REPO=0
SKIP_SOCKET_VMNET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skill-dir) SKILL_DIR="$2"; shift 2 ;;
    --repo-dir)  REPO_DIR="$2"; shift 2 ;;
    --skip-brew) SKIP_BREW=1; shift ;;
    --skip-skill) SKIP_SKILL=1; shift ;;
    --skip-repo)  SKIP_REPO=1; shift ;;
    --skip-socket-vmnet) SKIP_SOCKET_VMNET=1; shift ;;
    -h|--help)
      sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[err]\033[0m %s\n' "$*" >&2; exit 1; }

# --- 1. Preflight ---------------------------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || die "macOS only."
[[ "$(uname -m)" == "arm64" ]]  || warn "Not arm64; skill targets Apple Silicon. Continuing."

# --- 2. Homebrew deps -----------------------------------------------------
if [[ $SKIP_BREW -eq 0 ]]; then
  command -v brew >/dev/null || die "Homebrew required: https://brew.sh"
  log "Installing brew deps: lima, go-task, sops, age, socket_vmnet"
  for pkg in lima go-task sops age socket_vmnet; do
    if brew list --formula "$pkg" >/dev/null 2>&1; then
      log "  $pkg already installed"
    else
      brew install "$pkg"
    fi
  done
else
  log "Skipping brew step (--skip-brew)"
fi

# --- 3. socket_vmnet privileged install ----------------------------------
if [[ $SKIP_SOCKET_VMNET -eq 0 ]]; then
  if [[ ! -d /opt/socket_vmnet ]]; then
    log "Installing socket_vmnet under /opt (needs sudo)"
    sudo cp -RL /opt/homebrew/opt/socket_vmnet /opt/socket_vmnet
    sudo chown -R root:wheel /opt/socket_vmnet
  else
    log "/opt/socket_vmnet present"
  fi
  if [[ ! -f /etc/sudoers.d/lima ]]; then
    log "Writing /etc/sudoers.d/lima"
    limactl sudoers > /tmp/lima-sudoers
    sudo install -o root -m 0440 /tmp/lima-sudoers /etc/sudoers.d/lima
    rm -f /tmp/lima-sudoers
  else
    log "/etc/sudoers.d/lima present"
  fi
else
  log "Skipping socket_vmnet step (--skip-socket-vmnet)"
fi

# --- 4. Skill install -----------------------------------------------------
if [[ $SKIP_SKILL -eq 0 ]]; then
  log "Installing skill -> $SKILL_DIR"
  mkdir -p "$SKILL_DIR/reference"
  cp -f "$SCRIPT_DIR/skill/SKILL.md" "$SKILL_DIR/SKILL.md"
  cp -f "$SCRIPT_DIR/skill/reference/"*.md   "$SKILL_DIR/reference/"
  cp -f "$SCRIPT_DIR/skill/reference/"*.yaml "$SKILL_DIR/reference/"
else
  log "Skipping skill install (--skip-skill)"
fi

# --- 5. Repo skeleton -----------------------------------------------------
if [[ $SKIP_REPO -eq 0 ]]; then
  log "Materializing repo skeleton -> $REPO_DIR"
  mkdir -p "$REPO_DIR"
  # Use rsync to preserve existing per-VM files. The repo-skeleton ships
  # only base.yaml + examples/minimal.yaml under cloud-init/, and templates
  # under lima/templates/; user VM files live alongside untouched.
  rsync -a --ignore-existing "$SCRIPT_DIR/repo-skeleton/" "$REPO_DIR/"
  chmod +x "$REPO_DIR/scripts/"*.sh
  # symlink lima/instances/cloud-init -> ../../cloud-init (idempotent)
  if [[ ! -L "$REPO_DIR/lima/instances/cloud-init" ]]; then
    (cd "$REPO_DIR/lima/instances" && ln -sf ../../cloud-init cloud-init)
  fi
else
  log "Skipping repo skeleton (--skip-repo)"
fi

log "Done."
echo
echo "Next steps:"
echo "  1. cd $REPO_DIR"
echo "  2. task doctor   # verify host setup"
echo "  3. task --list   # see available verbs"
echo "  4. In Claude: open this directory; the linux-ai-lab skill auto-engages."
