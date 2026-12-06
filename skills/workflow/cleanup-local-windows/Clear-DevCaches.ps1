<#
.SYNOPSIS
  Clean developer caches on the Windows host:
    - npm cache, pnpm store (unreferenced packages), yarn cache, NuGet locals
    - VS Code / VS Code Insiders: cached VSIXs, logs, Cache, CachedData, superseded extension versions
  Missing tools are reported and skipped. The VS Code step is skipped under -Delete while VS Code runs.

  Dry run by default. -Delete applies.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-DevCaches.ps1 [-Delete]
#>
[CmdletBinding()]
param([switch]$Delete)
$ErrorActionPreference = 'Continue'
# Tools such as pnpm fail when started from a UNC path (e.g. \\wsl.localhost\...); work from the profile.
Set-Location -LiteralPath $env:USERPROFILE
. (Join-Path $PSScriptRoot 'CleanupHelpers.ps1')   # Remove-Tree / Clear-Folder: never follow junctions

function Format-Size([double]$b) {
  if ($b -ge 1GB) { return '{0:N1}G' -f ($b / 1GB) }
  if ($b -ge 1MB) { return '{0:N0}M' -f ($b / 1MB) }
  return '{0:N0}K' -f ($b / 1KB)
}
function Get-Size([string]$p) {
  if (-not $p -or -not (Test-Path -LiteralPath $p)) { return [int64]0 }
  $s = (Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
  if ($s) { return [int64]$s } else { return [int64]0 }
}
function Show-Size([string]$p) {
  if ($p -and (Test-Path -LiteralPath $p)) { Write-Output ('{0,8}  {1}' -f (Format-Size (Get-Size $p)), $p) }
}
function Step([string]$t) { Write-Output ''; Write-Output "==> $t" }
function Have([string]$n) { [bool](Get-Command $n -ErrorAction SilentlyContinue) }

$failed = New-Object System.Collections.Generic.List[string]
$handoff = New-Object System.Collections.Generic.List[string]
function Remove-Paths([string[]]$paths) {
  foreach ($p in $paths) {
    if (-not (Test-Path -LiteralPath $p)) { continue }
    Show-Size $p
    if ($Delete) {
      if (-not (Remove-Tree $p)) { $failed.Add($p) }
    }
  }
}
# Invoke-Tool NAME DESCRIPTION SCRIPTBLOCK: run the block under -Delete, else print what would run.
function Invoke-Tool([string]$name, [string]$desc, [scriptblock]$block) {
  if ($Delete) { & $block } else { Write-Output "Would run: $desc" }
}

# --- npm --------------------------------------------------------------------
Step 'npm cache'
if (Have npm) {
  $cache = (& npm config get cache 2>$null | Select-Object -First 1)
  if ($cache) { Show-Size (Join-Path $cache '_cacache') }
  Invoke-Tool npm 'npm cache clean --force' { & npm cache clean --force }
} else { Write-Output 'npm not found, skipping.' }

# --- pnpm -------------------------------------------------------------------
Step 'pnpm store'
if (Have pnpm) {
  $store = (& pnpm store path 2>$null | Select-Object -First 1)
  if ($store) { Show-Size $store }
  Invoke-Tool pnpm 'pnpm store prune' { & pnpm store prune }
} else { Write-Output 'pnpm not found, skipping.' }

# --- yarn -------------------------------------------------------------------
Step 'yarn cache'
if (Have yarn) {
  $ycache = (& yarn cache dir 2>$null | Select-Object -First 1)
  if ($ycache) { Show-Size $ycache }
  Invoke-Tool yarn 'yarn cache clean' { & yarn cache clean }
} else { Write-Output 'yarn not found, skipping.' }

# --- NuGet ------------------------------------------------------------------
Step 'NuGet locals'
if (Have dotnet) {
  foreach ($line in (& dotnet nuget locals all --list 2>$null)) {
    if ($line -match '^\s*[\w-]+:\s*(.+)$') { Show-Size $Matches[1].Trim() }
  }
  Invoke-Tool dotnet 'dotnet nuget locals all --clear' { & dotnet nuget locals all --clear }
} else { Write-Output 'dotnet not found, skipping.' }

# --- VS Code ----------------------------------------------------------------
Step 'VS Code caches and superseded extensions'
$editions = @(
  @{ Data = "$env:APPDATA\Code";               Ext = "$HOME\.vscode\extensions" },
  @{ Data = "$env:APPDATA\Code - Insiders";    Ext = "$HOME\.vscode-insiders\extensions" }
)
$running = Get-Process -Name 'Code', 'Code - Insiders' -ErrorAction SilentlyContinue
$vscPaths = New-Object System.Collections.Generic.List[string]
foreach ($e in $editions) {
  foreach ($sub in 'CachedExtensionVSIXs', 'logs', 'Cache', 'CachedData') {
    $p = Join-Path $e.Data $sub
    if (Test-Path -LiteralPath $p) { $vscPaths.Add($p) }
  }
  if (Test-Path -LiteralPath $e.Ext) {
    # Folder names look like publisher.name-1.2.3[-platform]; keep the newest version of each id.
    $groups = Get-ChildItem -LiteralPath $e.Ext -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^(.+?)-(\d+\.\d+\.\d+)' } |
      ForEach-Object { [pscustomobject]@{ Id = $Matches[1]; Version = [version]$Matches[2]; Path = $_.FullName } } |
      Group-Object Id
    foreach ($g in $groups) {
      if ($g.Count -gt 1) {
        $g.Group | Sort-Object Version | Select-Object -SkipLast 1 | ForEach-Object { $vscPaths.Add($_.Path) }
      }
    }
  }
}
if ($vscPaths.Count -eq 0) {
  Write-Output 'Nothing found.'
} elseif ($Delete -and $running) {
  $vscPaths | ForEach-Object { Show-Size $_ }
  Write-Output 'VS Code is running: skipped. Close every VS Code window, then run this script with -Delete again.'
  $handoff.Add('Close VS Code, then re-run Clear-DevCaches.ps1 -Delete')
} else {
  if ($running) { Write-Output 'Note: VS Code is running; close it before -Delete or this step is skipped.' }
  Remove-Paths $vscPaths
}

Write-Output ''
if ($failed.Count -gt 0) {
  Write-Output 'Could not remove (in use or access denied), skipped:'
  $failed | ForEach-Object { Write-Output "  $_" }
}
if ($Delete) { Write-Output 'Done.' } else { Write-Output 'Dry run. Re-run with -Delete to apply.' }
