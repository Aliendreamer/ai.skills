<#
.SYNOPSIS
  Remove the user's temp files older than a cutoff and the user's crash dumps.
    %TEMP%                      -> entries last written more than -OlderThanDays days ago (default 2)
    %LOCALAPPDATA%\CrashDumps   -> everything
  Locked items are skipped and listed at the end.

  Dry run by default. -Delete applies.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-UserTemp.ps1 [-OlderThanDays 7] [-Delete]
#>
[CmdletBinding()]
param(
  [ValidateRange(0, 3650)][int]$OlderThanDays = 2,
  [switch]$Delete
)
$ErrorActionPreference = 'Continue'
# Tools such as pnpm fail when started from a UNC path (e.g. \\wsl.localhost\...); work from the profile.
Set-Location -LiteralPath $env:USERPROFILE
. (Join-Path $PSScriptRoot 'CleanupHelpers.ps1')   # Remove-Tree / Clear-Folder: never follow junctions

function Format-Size([double]$b) {
  if ($b -ge 1GB) { return '{0:N1}G' -f ($b / 1GB) }
  if ($b -ge 1MB) { return '{0:N0}M' -f ($b / 1MB) }
  return '{0:N0}K' -f ($b / 1KB)
}
function Get-Size($item) {
  if (-not $item.PSIsContainer) { return [int64]$item.Length }
  $s = (Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -File -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
  if ($s) { return [int64]$s } else { return [int64]0 }
}

$cutoff = (Get-Date).AddDays(-$OlderThanDays)
$failed = New-Object System.Collections.Generic.List[string]

function Clear-Items([string]$title, $items) {
  Write-Output ''
  Write-Output "==> $title"
  $items = @($items | Where-Object { $_ })
  if ($items.Count -eq 0) { Write-Output 'Nothing to remove.'; return }
  $total = [int64]0
  foreach ($i in $items) {
    $total += (Get-Size $i)
    if ($Delete) {
      if (-not (Remove-Tree $i.FullName)) { $failed.Add($i.FullName) }
    }
  }
  Write-Output ('{0,8}  in {1} items' -f (Format-Size $total), $items.Count)
}

$temp = [IO.Path]::GetTempPath()
Clear-Items "$temp (older than $OlderThanDays days)" (
  Get-ChildItem -LiteralPath $temp -Force -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -lt $cutoff })

$dumps = Join-Path $env:LOCALAPPDATA 'CrashDumps'
if (Test-Path -LiteralPath $dumps) {
  Clear-Items $dumps (Get-ChildItem -LiteralPath $dumps -Force -ErrorAction SilentlyContinue)
} else {
  Write-Output ''; Write-Output "==> $dumps"; Write-Output 'None.'
}

Write-Output ''
if ($failed.Count -gt 0) {
  Write-Output "Could not remove $($failed.Count) items (in use or access denied), skipped:"
  $failed | Select-Object -First 20 | ForEach-Object { Write-Output "  $_" }
  if ($failed.Count -gt 20) { Write-Output "  ... and $($failed.Count - 20) more" }
}
if ($Delete) { Write-Output 'Done.' } else { Write-Output 'Dry run. Re-run with -Delete to remove these.' }
