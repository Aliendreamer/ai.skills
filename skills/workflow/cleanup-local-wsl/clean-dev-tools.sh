#!/usr/bin/env bash
# Clean developer tool leftovers:
#   - nvm: old Node versions (keeps the current one + the newest of each major)
#   - VS Code server: cached VSIXs, logs, superseded extension versions
#   - Gradle caches
#   - pnpm: unreferenced packages in the current store, older stores, older metadata caches
#   - corepack: its cached pnpm downloads (corepack is not relied on; Node 25+ no longer ships it)
#
# Dry run by default. Close VS Code windows connected to WSL before --delete.
# Usage:
#   clean-dev-tools.sh [--delete]
set -uo pipefail

DELETE=false
case "${1:-}" in
  --delete) DELETE=true ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 1 ;;
esac

# Run from $HOME so a project's .npmrc / pnpm-workspace.yaml cannot redirect store or cache paths.
cd "$HOME" || exit 1

step() { echo; echo "==> $*"; }
size() { du -sh "$@" 2>/dev/null | sort -rh; }
remove() {
  (( $# )) || return 0
  size "$@"
  if $DELETE; then rm -rf "$@"; fi
}

# --- nvm -------------------------------------------------------------------
step "nvm Node versions"
NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [[ -s "$NVM_DIR/nvm.sh" ]]; then
  # shellcheck disable=SC1091
  source "$NVM_DIR/nvm.sh"
  current=$(nvm current 2>/dev/null)
  mapfile -t installed < <(ls "$NVM_DIR/versions/node" 2>/dev/null | sort -V)
  declare -A newest=()
  for v in "${installed[@]}"; do newest[${v%%.*}]=$v; done   # sorted, so last wins
  old=()
  for v in "${installed[@]}"; do
    [[ "$v" == "$current" || "${newest[${v%%.*}]}" == "$v" ]] || old+=("$v")
  done
  echo "Keeping: $current ${newest[*]}" | tr ' ' '\n' | sort -uV | paste -sd' '
  if (( ${#old[@]} )); then
    echo "Removing: ${old[*]}"
    size "${old[@]/#/$NVM_DIR/versions/node/}"
    if $DELETE; then for v in "${old[@]}"; do nvm uninstall "$v"; done; fi
  else
    echo "Nothing to remove."
  fi
else
  echo "nvm not found, skipping."
fi

# --- VS Code server --------------------------------------------------------
step "VS Code server"
VSC="$HOME/.vscode-server"
if [[ -d "$VSC" ]]; then
  remove "$VSC/data/CachedExtensionVSIXs" "$VSC"/data/logs/*

  ext_old=()
  if [[ -d "$VSC/extensions" ]]; then
    declare -A last=()
    while IFS= read -r d; do
      id=$(sed -E 's/-[0-9]+\.[0-9]+\.[0-9]+.*//' <<<"$d")
      [[ -n "${last[$id]:-}" ]] && ext_old+=("$VSC/extensions/${last[$id]}")
      last[$id]=$d
    done < <(find "$VSC/extensions" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort -V)
  fi
  echo "Superseded extension versions: ${#ext_old[@]}"
  remove "${ext_old[@]}"
else
  echo "No ~/.vscode-server, skipping."
fi

# --- Gradle ----------------------------------------------------------------
step "Gradle caches"
if [[ -d "$HOME/.gradle/caches" ]]; then remove "$HOME/.gradle/caches"; else echo "None."; fi

# --- pnpm ------------------------------------------------------------------
# Nothing version-specific is hardcoded: "current" is whatever the installed pnpm reports. The vN in
# store/cache paths is pnpm's layout version, not the pnpm version (pnpm 12 still uses store/v11),
# so every other vN next to the current one is a leftover from an older pnpm.
step "pnpm"
if command -v pnpm >/dev/null; then
  echo "pnpm $(pnpm --version 2>/dev/null) at $(command -v pnpm)"

  store=$(pnpm store path 2>/dev/null)
  if [[ -d "$store" ]]; then
    echo "Current store: $store"
    size "$store"
    if $DELETE; then pnpm store prune; fi

    # Only touch siblings when the store sits in pnpm's own layout (<pnpm home>/store/vN).
    if [[ "$(basename "$(dirname "$store")")" == store ]]; then
      mapfile -t old_stores < <(find "$(dirname "$store")" -mindepth 1 -maxdepth 1 -type d \
        -name 'v[0-9]*' ! -path "$store" 2>/dev/null | sort -V)
      echo "Older stores: ${#old_stores[@]}"
      remove "${old_stores[@]}"
    else
      echo "Store is not in a pnpm 'store/' folder; leaving its siblings alone."
    fi

    pm_store="${PNPM_HOME:-$(dirname "$(dirname "$store")")}/package-manager-store"
    if [[ -d "$pm_store" ]]; then
      echo "Kept (pnpm's own versions): $pm_store"
      size "$pm_store"
    fi
  else
    echo "Could not resolve the store path; skipping store cleanup."
  fi

  # `pnpm config get cache-dir` prints "undefined" unless set, so fall back to the XDG default.
  cache=$(pnpm config get cache-dir 2>/dev/null)
  [[ -d "$cache" ]] || cache="${XDG_CACHE_HOME:-$HOME/.cache}/pnpm"
  [[ "$(basename "$cache")" == pnpm ]] || { echo "Cache dir $cache is not a 'pnpm' folder; skipping old caches."; cache=""; }
  mapfile -t caches < <([[ -n "$cache" ]] && find "$cache" -mindepth 1 -maxdepth 1 -type d -name 'v[0-9]*' 2>/dev/null | sort -V)
  if (( ${#caches[@]} > 1 )); then
    echo "Current metadata cache: ${caches[-1]}"
    echo "Older metadata caches: $(( ${#caches[@]} - 1 ))"
    remove "${caches[@]:0:${#caches[@]}-1}"
  fi
else
  echo "pnpm not found, skipping."
fi

# --- corepack --------------------------------------------------------------
# Not relied on: pnpm is installed standalone, and Node 25+ no longer ships corepack. Its cached pnpm
# downloads are leftovers; if a corepack shim is still the active pnpm it just re-downloads on use.
step "corepack pnpm cache"
cp_home="${COREPACK_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/node/corepack}"
cp_pnpm=()
for d in "$cp_home/v1/pnpm" "$cp_home/pnpm"; do [[ -d "$d" ]] && cp_pnpm+=("$d"); done
if (( ${#cp_pnpm[@]} )); then
  if command -v pnpm >/dev/null && [[ "$(readlink -f "$(command -v pnpm)")" == *corepack* ]]; then
    echo "Note: the active pnpm is a corepack shim; install pnpm standalone to stop relying on corepack."
  fi
  remove "${cp_pnpm[@]}"
else
  echo "None."
fi

echo
if $DELETE; then echo "Done. Run 'sudo fstrim -av' to release the space."
else echo "Dry run. Re-run with --delete to remove the above."; fi
