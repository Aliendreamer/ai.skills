<#
.SYNOPSIS
  Remove regenerable build output from project folders.
    node_modules, .next  -> anywhere under -Root
    bin, obj             -> only next to a .csproj/.fsproj/.vbproj (so real bin\ script folders survive)
  .git folders and symlinks/junctions are not entered.

  Dry run by default; lists what would go and the total size. -Delete removes it.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-ProjectBuilds.ps1 -Root D:\src
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-ProjectBuilds.ps1 -Root D:\src -Delete
#>
[CmdletBinding()]
param(
  # Folder to scan. Defaults to the first existing of ~\source\repos, ~\projects, ~\src.
  [string]$Root,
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
function Get-Size([string]$p) {
  $s = (Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
  if ($s) { return [int64]$s } else { return [int64]0 }
}

if (-not $Root) {
  foreach ($c in @("$HOME\source\repos", "$HOME\projects", "$HOME\src")) {
    if (Test-Path -LiteralPath $c -PathType Container) { $Root = $c; break }
  }
  if (-not $Root) { [Console]::Error.WriteLine('No default project folder found; pass -Root PATH.'); exit 1 }
}
if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
  [Console]::Error.WriteLine("No such directory: $Root"); exit 1
}
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath
Write-Output "Scanning $Root"

$projExt = @('.csproj', '.fsproj', '.vbproj')
$targets = New-Object System.Collections.Generic.List[string]
$stack = New-Object System.Collections.Stack
$stack.Push($Root)
while ($stack.Count -gt 0) {
  $dir = $stack.Pop()
  foreach ($c in (Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
    if ($c.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $n = $c.Name
    if ($n -eq '.git') { continue }
    if ($n -eq 'node_modules' -or $n -eq '.next') { $targets.Add($c.FullName); continue }
    if ($n -eq 'bin' -or $n -eq 'obj') {
      $hasProj = Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue |
                 Where-Object { $projExt -contains $_.Extension } | Select-Object -First 1
      if ($hasProj) { $targets.Add($c.FullName) }
      continue
    }
    $stack.Push($c.FullName)
  }
}

if ($targets.Count -eq 0) { Write-Output "Nothing to clean under $Root."; exit 0 }

$total = [int64]0
$failed = New-Object System.Collections.Generic.List[string]
$rows = foreach ($t in $targets) { $s = Get-Size $t; $total += $s; [pscustomobject]@{ Size = $s; Path = $t } }
foreach ($r in ($rows | Sort-Object Size -Descending)) {
  Write-Output ('{0,8}  {1}' -f (Format-Size $r.Size), $r.Path)
  if ($Delete) {
    if (-not (Remove-Tree $r.Path)) { $failed.Add($r.Path) }
  }
}
Write-Output '----'
Write-Output ('{0,8}  total in {1} folders' -f (Format-Size $total), $targets.Count)

if ($Delete) {
  if ($failed.Count -gt 0) {
    Write-Output ''
    Write-Output "Could not remove (in use or access denied), skipped:"
    $failed | ForEach-Object { Write-Output "  $_" }
  }
  Write-Output 'Done.'
} else {
  Write-Output 'Dry run. Re-run with -Delete to remove these.'
}
