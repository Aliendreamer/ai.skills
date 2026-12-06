#!/usr/bin/env bash
# Full WSL home cleanup, then fstrim.
#   1. Named git clones: git gc (--gc-repo), or remove (--remove-repo) when clean and pushed
#   2. Project build output          -> clean-project-builds
#   3. nvm / VS Code / Gradle+pnpm   -> clean-dev-tools
#
# Expects clean-project-builds and clean-dev-tools next to it or on PATH.
# Dry run by default. --no-trim skips the closing `sudo fstrim` (no sudo at all).
# Usage:
#   clean-all.sh [--delete] [--no-trim] [--root PATH] [--gc-repo PATH]... [--remove-repo PATH]...
#   --root defaults to ~/projects; --gc-repo / --remove-repo may be repeated.
set -uo pipefail

DELETE=false
TRIM=true
ROOT=""
GC_REPOS=()
RM_REPOS=()
need() { [[ -n "${2:-}" ]] || { echo "$1 needs a PATH" >&2; exit 1; }; }
while (( $# )); do
  case "$1" in
    --delete) DELETE=true ;;
    --no-trim) TRIM=false ;;
    --root) need "$1" "${2:-}"; ROOT="$2"; shift ;;
    --gc-repo) need "$1" "${2:-}"; GC_REPOS+=("$2"); shift ;;
    --remove-repo) need "$1" "${2:-}"; RM_REPOS+=("$2"); shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done
PASS=(); $DELETE && PASS=(--delete)

HERE=$(dirname "$(readlink -f "$0")")
find_tool() {
  local t
  for t in "$HERE/$1" "$HERE/$1.sh" "$(command -v "$1" 2>/dev/null)"; do
    [[ -n "$t" && -x "$t" ]] && { echo "$t"; return; }
  done
  echo "Missing $1 (put it next to this script or on PATH)" >&2; exit 1
}
PROJECT_BUILDS=$(find_tool clean-project-builds) || exit 1
DEV_TOOLS=$(find_tool clean-dev-tools) || exit 1

step() { echo; echo "######## $*"; }
disk() { df -h --output=size,used,avail,pcent / | sed "s/^/  /"; }

# repo_status PATH: print size and warnings; sets $dirty / $unpushed. Returns 1 if not a git clone.
repo_status() {
  [[ -d "$1/.git" ]] || { echo "$1: not a git clone, skipping."; return 1; }
  du -sh "$1" "$1/.git"
  dirty=$(git -C "$1" status --porcelain | head -1)
  unpushed=$(git -C "$1" log --branches --not --remotes --oneline | head -5)
  [[ -n "$dirty" ]]    && echo "Has uncommitted changes."
  [[ -n "$unpushed" ]] && { echo "Has unpushed commits:"; echo "$unpushed"; }
  return 0
}

echo "Disk before:"; disk
before=$(df --output=used -B1 / | tail -1)

# --- 1. Named git clones ---------------------------------------------------
step "1. Git clones"
if (( ${#GC_REPOS[@]} + ${#RM_REPOS[@]} == 0 )); then
  echo "None named (--gc-repo / --remove-repo), skipping."
fi
for repo in "${GC_REPOS[@]}"; do
  repo_status "$repo" || continue
  if $DELETE; then git -C "$repo" gc --prune=now; else echo "Would run: git -C $repo gc --prune=now"; fi
done
for repo in "${RM_REPOS[@]}"; do
  repo_status "$repo" || continue
  if [[ -n "$dirty$unpushed" ]]; then
    echo "Refusing to remove $repo: commit/push first."
  elif $DELETE; then
    rm -rf "$repo" && echo "Removed $repo."
  else
    echo "Would remove the clone $repo."
  fi
done

# --- 2. Project build output -----------------------------------------------
step "2. Project build output"
"$PROJECT_BUILDS" "${PASS[@]}" ${ROOT:+"$ROOT"} | tail -3

# --- 3. Dev tools ----------------------------------------------------------
step "3. nvm / VS Code server / Gradle + pnpm"
"$DEV_TOOLS" "${PASS[@]}"

# --- fstrim ----------------------------------------------------------------
if $DELETE; then
  if $TRIM; then
    step "fstrim"
    sudo fstrim -av
  fi
  after=$(df --output=used -B1 / | tail -1)
  echo
  echo "Disk after:"; disk
  echo "Freed ~$(( (before - after) / 1024 / 1024 )) MiB."
  $TRIM || echo "Skipped fstrim (--no-trim). Run 'sudo fstrim -av' to release the space."
  echo "Windows side (PowerShell): wsl --shutdown; wsl --manage <DistroName> --set-sparse true"
else
  echo
  echo "Dry run. Re-run with --delete to apply."
fi
