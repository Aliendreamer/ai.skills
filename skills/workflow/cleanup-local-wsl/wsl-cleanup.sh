#!/usr/bin/env bash
# WSL disk cleanup: clears package caches, apt, journal logs, then trims the disk
# so the freed blocks can be reclaimed by the Windows-side ext4.vhdx.
#
# Dry run by default: lists each command it would run and the cache sizes it can measure.
# Needs sudo when applied (apt, journal, fstrim).
# Usage:
#   wsl-cleanup.sh [--delete]             # caches + apt + journal + fstrim
#   wsl-cleanup.sh [--delete] --browsers  # also remove Cypress / Playwright browser binaries
#   wsl-cleanup.sh [--delete] --docker    # also run `docker system prune -a` (no volumes)
set -uo pipefail

DELETE=false
BROWSERS=false
DOCKER=false
for arg in "$@"; do
  case "$arg" in
    --delete)   DELETE=true ;;
    --browsers) BROWSERS=true ;;
    --docker)   DOCKER=true ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

# Run from $HOME so a project's .npmrc / pnpm-workspace.yaml cannot redirect store or cache paths.
cd "$HOME" || exit 1

have() { command -v "$1" >/dev/null 2>&1; }
step() { echo; echo "==> $*"; }
size() { local d; for d in "$@"; do [[ -e "$d" ]] && du -sh "$d" 2>/dev/null; done; }
# run CMD... : run it with --delete, otherwise print it.
run() {
  if $DELETE; then "$@"; else echo "Would run: $*"; fi
}
# tool NAME CMD... : run CMD if NAME is installed, else report it as skipped.
tool() {
  local name=$1; shift
  if have "$name"; then run "$@"; else echo "$name not found, skipping."; fi
}

before=$(df --output=used -B1 / | tail -1)

step "Package manager caches"
$DELETE || size ~/.cache/yarn ~/.cache/uv ~/.npm/_cacache ~/.nuget/packages ~/.cache/typescript
tool yarn   yarn cache clean
tool uv     uv cache clean --force
tool pnpm   pnpm store prune
tool npm    npm cache clean --force
tool dotnet dotnet nuget locals all --clear
run rm -rf ~/.cache/typescript

if $BROWSERS; then
  step "Test browser binaries"
  $DELETE || size ~/.cache/Cypress ~/.cache/ms-playwright ~/.cache/ms-playwright-mcp
  run rm -rf ~/.cache/Cypress ~/.cache/ms-playwright ~/.cache/ms-playwright-mcp
fi

if $DOCKER; then
  step "Docker (unused images, containers, networks)"
  if have docker; then
    $DELETE || docker system df 2>/dev/null
    run docker system prune -a -f
  else
    echo "docker not found, skipping."
  fi
fi

step "apt + journal"
$DELETE || size /var/cache/apt/archives /var/log/journal
run sudo apt-get autoremove --purge -y
run sudo apt-get clean
run sudo journalctl --vacuum-size=200M

step "fstrim"
run sudo fstrim -av

echo
if $DELETE; then
  after=$(df --output=used -B1 / | tail -1)
  echo "Freed ~$(( (before - after) / 1024 / 1024 )) MiB inside WSL."
  echo "To shrink ext4.vhdx on Windows (PowerShell): wsl --shutdown, then"
  echo "  wsl --manage <DistroName> --set-sparse true   (one-time)"
else
  echo "Dry run. Re-run with --delete to apply (needs sudo)."
fi
