<#
.SYNOPSIS
  Run every cleanup step that needs no elevation, in order, then print the elevated hand-off:
    1. Project build output   -> Clear-ProjectBuilds.ps1 (-Root)
    2. Developer caches       -> Clear-DevCaches.ps1
    3. User temp + crash dumps -> Clear-UserTemp.ps1 (-OlderThanDays)
  Shows free space per fixed drive before (and after, with -Delete).

  Dry run by default. -Delete applies. Expects the scripts next to it.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Clear-All.ps1 [-Root D:\src] [-OlderThanDays 7] [-Delete]
#>
[CmdletBinding()]
param(
  [string]$Root,
  [ValidateRange(0, 3650)][int]$OlderThanDays = 2,
  [switch]$Delete
)
$ErrorActionPreference = 'Continue'
# Tools such as pnpm fail when started from a UNC path (e.g. \\wsl.localhost\...); work from the profile.
Set-Location -LiteralPath $env:USERPROFILE
$here = $PSScriptRoot

function Show-Drives {
  Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue | ForEach-Object {
    '  {0}  {1,7:N1} GB free of {2,7:N1} GB' -f $_.DeviceID, ($_.FreeSpace / 1GB), ($_.Size / 1GB)
  }
}
function Get-Free { [int64](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace }
function Step([string]$t) { Write-Output ''; Write-Output "######## $t" }

foreach ($s in 'Clear-ProjectBuilds.ps1', 'Clear-DevCaches.ps1', 'Clear-UserTemp.ps1') {
  if (-not (Test-Path -LiteralPath (Join-Path $here $s))) {
    [Console]::Error.WriteLine("Missing $s (keep it next to this script)."); exit 1
  }
}

Write-Output 'Free space before:'; Show-Drives
$before = Get-Free

$pb = @{ Delete = $Delete }
if ($Root) { $pb.Root = $Root }
Step '1. Project build output'
& (Join-Path $here 'Clear-ProjectBuilds.ps1') @pb

Step '2. Developer caches'
& (Join-Path $here 'Clear-DevCaches.ps1') -Delete:$Delete

Step '3. User temp and crash dumps'
& (Join-Path $here 'Clear-UserTemp.ps1') -OlderThanDays $OlderThanDays -Delete:$Delete

$run = "powershell -NoProfile -ExecutionPolicy Bypass -File"
Write-Output ''
if ($Delete) {
  Write-Output 'Free space after:'; Show-Drives
  Write-Output ('Freed ~{0:N0} MiB on {1} (other activity on the drive skews this).' -f (((Get-Free) - $before) / 1MB), $env:SystemDrive)
} else {
  Write-Output 'Dry run. Re-run with -Delete to apply.'
}
Write-Output ''
Write-Output 'Needs an administrator PowerShell (run these yourself):'
Write-Output "  $run `"$here\Clear-SystemElevated.ps1`" -Delete   # Windows temp, Update cache, DISM, Recycle Bin"
Write-Output "  $run `"$here\Compress-DockerDisk.ps1`" -Delete    # stops Docker Desktop and WSL, compacts its disk"
Write-Output 'WSL distro disk (ext4.vhdx): use the cleanup-local-wsl skill (wsl-compact.sh).'
