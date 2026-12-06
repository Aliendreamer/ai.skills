<#
.SYNOPSIS
  System-wide cleanup that needs an administrator PowerShell (-Delete only):
    - C:\Windows\Temp
    - Delivery Optimization cache          (Delete-DeliveryOptimizationCache)
    - Windows Update download cache        (SoftwareDistribution\Download; stops/starts wuauserv and bits)
    - Component store                      (DISM /Online /Cleanup-Image /StartComponentCleanup, can take minutes;
                                            superseded updates can no longer be uninstalled afterwards)
    - Recycle Bin, all drives              (Clear-RecycleBin; user files, not regenerable)

  Dry run by default and needs no elevation: shows sizes ("size unknown" where unreadable) and the commands.
  -Delete exits non-zero without an administrator token, before removing anything.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-SystemElevated.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-SystemElevated.ps1 -Delete   # admin PowerShell
#>
[CmdletBinding()]
param(
  [switch]$Delete,
  # Leave the Recycle Bin alone.
  [switch]$SkipRecycleBin,
  # Skip the DISM component cleanup.
  [switch]$SkipDism
)
$ErrorActionPreference = 'Continue'
# Tools such as pnpm fail when started from a UNC path (e.g. \\wsl.localhost\...); work from the profile.
Set-Location -LiteralPath $env:USERPROFILE

function Format-Size([double]$b) {
  if ($b -ge 1GB) { return '{0:N1}G' -f ($b / 1GB) }
  if ($b -ge 1MB) { return '{0:N0}M' -f ($b / 1MB) }
  return '{0:N0}K' -f ($b / 1KB)
}
# Show-Size PATH: size, or "size unknown" when part of it can't be read.
function Show-Size([string]$p) {
  if (-not (Test-Path -LiteralPath $p -ErrorAction SilentlyContinue)) { Write-Output "    none  $p"; return }
  $errs = $null
  $s = (Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue -ErrorVariable errs |
        Measure-Object -Property Length -Sum).Sum
  if ($errs) { Write-Output "    size unknown (not readable without admin)  $p" }
  else { Write-Output ('{0,8}  {1}' -f (Format-Size ([double]$s)), $p) }
}
function Step([string]$t) { Write-Output ''; Write-Output "==> $t" }
function Clear-Folder([string]$p) {
  Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if ($Delete -and -not $isAdmin) {
  [Console]::Error.WriteLine('This needs an administrator PowerShell (Run as administrator). Nothing was removed.')
  exit 1
}

$win = $env:SystemRoot

Step 'Windows temp'
Show-Size "$win\Temp"
if ($Delete) { Clear-Folder "$win\Temp" } else { Write-Output "Would empty $win\Temp" }

Step 'Delivery Optimization cache'
Show-Size "$win\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"
if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
  if ($Delete) { Delete-DeliveryOptimizationCache -Force } else { Write-Output 'Would run: Delete-DeliveryOptimizationCache -Force' }
} else { Write-Output 'Delete-DeliveryOptimizationCache not available, skipping.' }

Step 'Windows Update download cache'
$wu = "$win\SoftwareDistribution\Download"
Show-Size $wu
if ($Delete) {
  Stop-Service -Name wuauserv, bits -Force -ErrorAction SilentlyContinue
  Clear-Folder $wu
  Start-Service -Name bits, wuauserv -ErrorAction SilentlyContinue
} else { Write-Output "Would stop wuauserv + bits, empty $wu, start them again" }

Step 'Component store (DISM)'
if ($SkipDism) { Write-Output 'Skipped (-SkipDism).' }
elseif ($Delete) { & dism.exe /Online /Cleanup-Image /StartComponentCleanup }
else { Write-Output 'Would run: DISM /Online /Cleanup-Image /StartComponentCleanup  (slow; no /ResetBase)' }

Step 'Recycle Bin (all drives)'
try {
  $rb = (New-Object -ComObject Shell.Application).NameSpace(10).Items()
  $rbSize = ($rb | ForEach-Object { $_.ExtendedProperty('System.Size') } | Measure-Object -Sum).Sum
  Write-Output ('{0,8}  in {1} items' -f (Format-Size ([double]$rbSize)), $rb.Count)
} catch { Write-Output '    size unknown  Recycle Bin' }
if ($SkipRecycleBin) { Write-Output 'Skipped (-SkipRecycleBin).' }
elseif ($Delete) { Clear-RecycleBin -Force -ErrorAction SilentlyContinue }
else { Write-Output 'Would run: Clear-RecycleBin -Force  (deleted files cannot be restored afterwards)' }

Write-Output ''
if ($Delete) { Write-Output 'Done.' }
else { Write-Output 'Dry run. Re-run with -Delete from an administrator PowerShell to apply.' }
