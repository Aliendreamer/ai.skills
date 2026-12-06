#!/usr/bin/env bash
# Remove old Node versions installed by nvm.
# Keeps only the current version and the `default` alias target; everything
# else is removed.
#
# Dry run by default.
# Usage:
#   clean-nvm.sh [--delete]
set -uo pipefail

DELETE=false
case "${1:-}" in
  --delete) DELETE=true ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 1 ;;
esac

NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
[[ -s "$NVM_DIR/nvm.sh" ]] || { echo "nvm not found in $NVM_DIR" >&2; exit 1; }
# shellcheck disable=SC1091
source "$NVM_DIR/nvm.sh"

current=$(nvm current 2>/dev/null)
default=$(nvm version default 2>/dev/null)
mapfile -t installed < <(ls "$NVM_DIR/versions/node" 2>/dev/null | sort -V)
(( ${#installed[@]} )) || { echo "No Node versions installed."; exit 0; }

keep=() old=()
for v in "${installed[@]}"; do
  if [[ "$v" == "$current" || "$v" == "$default" ]]; then
    keep+=("$v")
  else
    old+=("$v")
  fi
done

echo "Current: $current   Default: $default"
echo "Keeping: ${keep[*]}"
if (( ${#old[@]} == 0 )); then
  echo "Nothing to remove."
  exit 0
fi
echo "Removing:"
du -sh "${old[@]/#/$NVM_DIR/versions/node/}" 2>/dev/null
du -ch "${old[@]/#/$NVM_DIR/versions/node/}" 2>/dev/null | tail -1

if $DELETE; then
  for v in "${old[@]}"; do nvm uninstall "$v"; done
  nvm cache clear
  echo "Done."
else
  echo "Dry run. Re-run with --delete to remove these."
fi
