#!/usr/bin/env bash
# Give freed WSL disk space back to Windows:
#   fstrim, then (from a detached Windows PowerShell) wsl --shutdown
#   and wsl --manage <distro> --set-sparse true.
#
# The PowerShell window is started detached so it survives the shutdown,
# and stays open to show the result. This WILL close every WSL session,
# including VS Code remote windows. Save your work first.
#
# Usage:
#   wsl-compact.sh
set -uo pipefail

DISTRO="${WSL_DISTRO_NAME:-}"
[[ -n "$DISTRO" ]] || { echo "Not running inside WSL (WSL_DISTRO_NAME is empty)." >&2; exit 1; }
command -v powershell.exe >/dev/null || { echo "powershell.exe not reachable (WSL interop disabled?)." >&2; exit 1; }

echo "Distro: $DISTRO"
echo "This will shut down ALL WSL sessions. Continue? [y/N]"
read -r answer
[[ "$answer" == [yY]* ]] || { echo "Aborted."; exit 0; }

echo "==> fstrim"
sudo fstrim -av

echo "==> Handing over to Windows PowerShell"
inner="wsl --shutdown; Start-Sleep -Seconds 3; wsl --manage '$DISTRO' --set-sparse true; Write-Host ''; Write-Host 'Done. Close this window, then reopen WSL.'"
powershell.exe -NoProfile -Command \
  "Start-Process powershell -ArgumentList '-NoExit','-NoProfile','-Command',\"$inner\""

echo "WSL is shutting down now..."
