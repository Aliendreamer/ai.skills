#!/usr/bin/env bash
# Remove regenerable build output from project folders.
#   node_modules, .next      -> anywhere
#   bin, obj                 -> only next to a .csproj/.fsproj/.vbproj (so real bin/ script dirs survive)
#
# Dry run by default; lists what would go and the total size.
# Usage:
#   clean-project-builds.sh [--delete] [ROOT]     (ROOT defaults to ~/projects)
set -uo pipefail

DELETE=false
ROOT="$HOME/projects"
for arg in "$@"; do
  case "$arg" in
    --delete) DELETE=true ;;
    -*) echo "Unknown option: $arg" >&2; exit 1 ;;
    *) ROOT="$arg" ;;
  esac
done
[[ -d "$ROOT" ]] || { echo "No such directory: $ROOT" >&2; exit 1; }

disk() { df -h --output=size,used,avail,pcent / | sed "s/^/  /"; }
echo "Disk before:"; disk
before=$(df --output=used -B1 / | tail -1)
echo

targets=()
while IFS= read -r -d '' dir; do
  name=$(basename "$dir")
  if [[ "$name" == bin || "$name" == obj ]]; then
    compgen -G "$(dirname "$dir")/*.[cfv][sb]proj" >/dev/null || continue
  fi
  targets+=("$dir")
done < <(find "$ROOT" -name .git -prune -o -type d \
           \( -name node_modules -o -name .next -o -name bin -o -name obj \) -prune -print0 2>/dev/null)

if (( ${#targets[@]} == 0 )); then
  echo "Nothing to clean under $ROOT."
  exit 0
fi

du -sh "${targets[@]}" 2>/dev/null | sort -rh
echo "----"
du -ch "${targets[@]}" 2>/dev/null | tail -1 | sed 's/total/total in '"${#targets[@]}"' folders/'

if $DELETE; then
  rm -rf "${targets[@]}"
  after=$(df --output=used -B1 / | tail -1)
  echo
  echo "Disk after:"; disk
  echo "Freed ~$(( (before - after) / 1024 / 1024 )) MiB. Run 'sudo fstrim -av' to release it to Windows."
else
  echo "Dry run. Re-run with --delete to remove these."
fi
